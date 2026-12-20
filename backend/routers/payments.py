import hashlib
import json
from datetime import timedelta
from typing import Any, Dict, Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Request, status
from sqlalchemy.orm import Session, joinedload

from .. import auth_utils, models, schemas
from ..config import settings
from ..database import get_db
from ..razorpay_client import (
    RazorpayApiError,
    RazorpayRouteClient,
    get_razorpay_client,
    map_razorpay_error_to_http,
    verify_checkout_signature,
    verify_webhook_signature,
)
from .auth import get_current_user

router = APIRouter(tags=["payments"])


def _serialize_payment(
    payment: models.Payment,
    booking: Optional[models.Booking] = None,
) -> schemas.PaymentResponse:
    b = booking or payment.booking
    customer_user = b.customer if b else payment.customer
    return schemas.PaymentResponse(
        id=payment.id,
        booking_id=payment.booking_id,
        customer_id=payment.customer_id,
        worker_profile_id=payment.worker_profile_id,
        amount_paise=payment.amount_paise,
        commission_paise=payment.commission_paise,
        worker_amount_paise=payment.worker_amount_paise,
        commission_percent=payment.commission_percent,
        currency=payment.currency,
        razorpay_order_id=payment.razorpay_order_id,
        razorpay_payment_id=payment.razorpay_payment_id,
        razorpay_transfer_id=payment.razorpay_transfer_id,
        razorpay_refund_id=payment.razorpay_refund_id,
        status=payment.status,
        failure_reason=payment.failure_reason,
        service_type=b.service_type if b else "",
        customer_name=customer_user.name if customer_user else "",
        booking_status=b.status if b else "",
        customer_confirmed_at=b.customer_confirmed_at if b else None,
        dispute_status=b.dispute_status if b else None,
        dispute_reason=b.dispute_reason if b else None,
        created_at=payment.created_at,
        updated_at=payment.updated_at,
    )


def _get_booking_with_relations_or_404(
    db: Session,
    booking_id: int,
) -> models.Booking:
    booking = (
        db.query(models.Booking)
        .options(
            joinedload(models.Booking.customer),
            joinedload(models.Booking.worker_profile).joinedload(models.WorkerProfile.user),
        )
        .filter(models.Booking.id == booking_id)
        .first()
    )
    if booking is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Job booking not found.",
        )
    return booking


def _get_latest_payment_for_booking(
    db: Session,
    booking_id: int,
) -> Optional[models.Payment]:
    return (
        db.query(models.Payment)
        .filter(models.Payment.booking_id == booking_id)
        .order_by(models.Payment.id.desc())
        .first()
    )


def release_booking_payout(
    db: Session,
    booking: models.Booking,
    payment: models.Payment,
    rzp: RazorpayRouteClient,
) -> models.Payment:
    if payment.status == "released":
        return payment
    if payment.status not in {"paid", "held"}:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Cannot release payout in status '{payment.status}'.",
        )
    if not payment.razorpay_transfer_id and payment.razorpay_payment_id:
        try:
            transfers = rzp.fetch_payment_transfers(payment.razorpay_payment_id)
            if transfers:
                payment.razorpay_transfer_id = transfers[0].get("id")
        except RazorpayApiError:
            pass

    if not payment.razorpay_transfer_id:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Route transfer ID not yet recorded for this payment.",
        )

    try:
        rzp.release_transfer(payment.razorpay_transfer_id)
    except RazorpayApiError as exc:
        raise map_razorpay_error_to_http(exc) from exc

    payment.status = "released"
    payment.updated_at = auth_utils.utcnow()
    db.commit()
    db.refresh(payment)
    return payment


def refund_booking_payment(
    db: Session,
    booking: models.Booking,
    payment: models.Payment,
    rzp: RazorpayRouteClient,
    *,
    reason: str,
) -> models.Payment:
    if payment.status == "refunded":
        return payment
    if payment.status not in {"paid", "held"} or not payment.razorpay_payment_id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Only paid or held payments with a payment ID can be refunded.",
        )
    try:
        refund = rzp.refund_payment(
            payment_id=payment.razorpay_payment_id,
            amount_paise=payment.amount_paise,
            notes={"job_id": str(booking.id), "reason": reason},
        )
    except RazorpayApiError as exc:
        raise map_razorpay_error_to_http(exc) from exc

    payment.razorpay_refund_id = refund.get("id")
    payment.status = "refunded"
    payment.updated_at = auth_utils.utcnow()
    db.commit()
    db.refresh(payment)
    return payment


@router.post("/jobs/{booking_id}/pay", response_model=schemas.JobPayOrderResponse)
@router.post("/bookings/{booking_id}/pay", response_model=schemas.JobPayOrderResponse, include_in_schema=False)
def create_job_payment_order(
    booking_id: int,
    payload: schemas.JobPayRequest = schemas.JobPayRequest(),
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
    rzp: RazorpayRouteClient = Depends(get_razorpay_client),
):
    booking = _get_booking_with_relations_or_404(db, booking_id)
    if current_user.role != "Customer" or booking.customer_id != current_user.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only the customer who requested this job can pay for it.",
        )
    if booking.status in {"Cancelled", "Rejected"}:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Cannot pay for a '{booking.status}' job.",
        )

    wp = booking.worker_profile
    if wp is None or not wp.razorpay_account_id or wp.kyc_status != "activated":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Worker payout account is not activated yet.",
        )

    existing_active = (
        db.query(models.Payment)
        .filter(
            models.Payment.booking_id == booking.id,
            models.Payment.status.in_(["paid", "held", "released"]),
        )
        .first()
    )
    if existing_active is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Job #{booking.id} already has a {existing_active.status} payment.",
        )

    amount_inr = (
        payload.amount_inr
        if payload.amount_inr is not None
        else (booking.agreed_price if booking.agreed_price and booking.agreed_price > 0 else wp.starting_price)
    )
    amount_paise = int(round((amount_inr or 0.0) * 100))
    if amount_paise < 100:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Minimum payable amount is INR 1.00 (100 paise).",
        )

    commission_percent = settings.commission_percent
    commission_paise = int((amount_paise * commission_percent) // 100)
    worker_amount_paise = amount_paise - commission_paise

    try:
        order = rzp.create_order_with_transfer(
            amount_paise=amount_paise,
            receipt=f"job_{booking.id}_{int(auth_utils.utcnow().timestamp())}",
            worker_account_id=wp.razorpay_account_id,
            worker_amount_paise=worker_amount_paise,
            booking_id=booking.id,
        )
    except RazorpayApiError as exc:
        raise map_razorpay_error_to_http(exc) from exc

    now = auth_utils.utcnow()
    transfers = order.get("transfers") or []
    initial_transfer_id = (
        transfers[0].get("id")
        if transfers and isinstance(transfers[0], dict)
        else None
    )

    payment = models.Payment(
        booking_id=booking.id,
        customer_id=current_user.id,
        worker_profile_id=wp.id,
        amount_paise=amount_paise,
        commission_paise=commission_paise,
        worker_amount_paise=worker_amount_paise,
        commission_percent=commission_percent,
        currency="INR",
        razorpay_order_id=order["id"],
        razorpay_transfer_id=initial_transfer_id,
        status="created",
        created_at=now,
        updated_at=now,
    )
    db.add(payment)
    db.commit()
    db.refresh(payment)

    return schemas.JobPayOrderResponse(
        payment_id=payment.id,
        booking_id=booking.id,
        order_id=payment.razorpay_order_id,
        amount=payment.amount_paise,
        commission_paise=payment.commission_paise,
        worker_amount_paise=payment.worker_amount_paise,
        currency=payment.currency,
        key_id=rzp.key_id,
    )


@router.post("/payments/verify", response_model=schemas.PaymentResponse)
def verify_payment(
    payload: schemas.PaymentVerifyRequest,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    payment = (
        db.query(models.Payment)
        .options(
            joinedload(models.Payment.booking).joinedload(models.Booking.customer),
            joinedload(models.Payment.customer),
        )
        .filter(models.Payment.razorpay_order_id == payload.razorpay_order_id)
        .first()
    )
    if payment is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Payment order not found.",
        )
    if current_user.role != "Customer" or payment.customer_id != current_user.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="You do not have permission to verify this payment.",
        )

    if not verify_checkout_signature(
        order_id=payload.razorpay_order_id,
        payment_id=payload.razorpay_payment_id,
        signature=payload.razorpay_signature,
    ):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid payment signature.",
        )

    payment.razorpay_payment_id = payload.razorpay_payment_id
    if payment.status in {"created", "failed"}:
        payment.status = "paid"
    payment.failure_reason = None
    payment.updated_at = auth_utils.utcnow()
    db.commit()
    db.refresh(payment)
    return _serialize_payment(payment)


@router.get("/jobs/{booking_id}/payment", response_model=schemas.PaymentResponse)
def get_job_payment(
    booking_id: int,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    booking = _get_booking_with_relations_or_404(db, booking_id)
    is_customer = booking.customer_id == current_user.id
    is_worker = (
        booking.worker_profile is not None
        and booking.worker_profile.user_id == current_user.id
    )
    if not (is_customer or is_worker or current_user.role == "Admin"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Not allowed to view payment for this job.",
        )

    payment = _get_latest_payment_for_booking(db, booking_id)
    if payment is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="No payment created for this job yet.",
        )
    return _serialize_payment(payment, booking)


@router.post("/jobs/{booking_id}/confirm-completion", response_model=schemas.PaymentResponse)
def confirm_job_completion(
    booking_id: int,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
    rzp: RazorpayRouteClient = Depends(get_razorpay_client),
):
    booking = _get_booking_with_relations_or_404(db, booking_id)
    if current_user.role != "Customer" or booking.customer_id != current_user.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only the customer can confirm completion and release payout.",
        )
    if booking.status != "Completed":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Worker must mark the job complete first.",
        )
    if booking.dispute_status == "open":
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Cannot release payout while a dispute is open.",
        )

    now = auth_utils.utcnow()
    booking.customer_confirmed_at = now
    booking.updated_at = now
    db.commit()

    payment = _get_latest_payment_for_booking(db, booking.id)
    if payment is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="No payment found for this job.",
        )
    if payment.status in {"paid", "held"}:
        payment = release_booking_payout(db, booking, payment, rzp)
    return _serialize_payment(payment, booking)


@router.post("/jobs/{booking_id}/release-payout", response_model=schemas.PaymentResponse)
def release_payout_after_window(
    booking_id: int,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
    rzp: RazorpayRouteClient = Depends(get_razorpay_client),
):
    booking = _get_booking_with_relations_or_404(db, booking_id)
    is_customer = booking.customer_id == current_user.id
    is_worker = (
        booking.worker_profile is not None
        and booking.worker_profile.user_id == current_user.id
    )
    if not (is_customer or is_worker or current_user.role == "Admin"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Not authorized to release payout.",
        )
    if booking.status != "Completed":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Job is not completed yet.",
        )
    if booking.dispute_status == "open":
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Payout is frozen while a dispute is open.",
        )

    now = auth_utils.utcnow()
    completed_at = booking.completed_at or booking.updated_at
    if completed_at.tzinfo is None:
        from datetime import timezone

        completed_at = completed_at.replace(tzinfo=timezone.utc)
    past_24h = (now - completed_at) >= timedelta(hours=24)

    if booking.customer_confirmed_at is None and not past_24h:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Waiting for customer confirmation or 24-hour hold window with no dispute.",
        )

    payment = _get_latest_payment_for_booking(db, booking.id)
    if payment is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="No payment found for this job.",
        )
    payment = release_booking_payout(db, booking, payment, rzp)
    return _serialize_payment(payment, booking)


@router.post("/jobs/{booking_id}/dispute", response_model=schemas.PaymentResponse)
def open_job_dispute(
    booking_id: int,
    payload: schemas.JobDisputeRequest,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    booking = _get_booking_with_relations_or_404(db, booking_id)
    if current_user.role != "Customer" or booking.customer_id != current_user.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only the job customer can raise a dispute.",
        )
    if booking.status in {"Cancelled", "Rejected"}:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Cannot dispute a '{booking.status}' job.",
        )

    payment = _get_latest_payment_for_booking(db, booking.id)
    if payment is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="No payment record exists to place on hold.",
        )
    if payment.status in {"released", "refunded"}:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Payment has already been {payment.status}.",
        )

    booking.dispute_status = "open"
    booking.dispute_reason = payload.reason.strip()
    booking.updated_at = auth_utils.utcnow()
    db.commit()
    db.refresh(booking)
    return _serialize_payment(payment, booking)


@router.post("/admin/jobs/{booking_id}/resolve-dispute", response_model=schemas.PaymentResponse)
def admin_resolve_dispute(
    booking_id: int,
    payload: schemas.DisputeResolveRequest,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
    rzp: RazorpayRouteClient = Depends(get_razorpay_client),
):
    if current_user.role != "Admin":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Admin privileges required to resolve disputes.",
        )
    booking = _get_booking_with_relations_or_404(db, booking_id)
    payment = _get_latest_payment_for_booking(db, booking.id)
    if payment is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="No payment found for this job.",
        )

    if payload.decision == "release":
        booking.dispute_status = "resolved_release"
        payment = release_booking_payout(db, booking, payment, rzp)
    else:
        booking.dispute_status = "resolved_refund"
        payment = refund_booking_payment(
            db,
            booking,
            payment,
            rzp,
            reason=f"Admin resolved dispute #{booking.id} with refund",
        )
    booking.updated_at = auth_utils.utcnow()
    db.commit()
    return _serialize_payment(payment, booking)


def _extract_entity(payload: Dict[str, Any], key: str) -> Dict[str, Any]:
    return (
        ((payload.get("payload") or {}).get(key) or {}).get("entity")
        or {}
    )


def _sync_worker_kyc_from_webhook(
    db: Session,
    event_type: str,
    data: Dict[str, Any],
) -> None:
    account_entity = _extract_entity(data, "account")
    product_entity = _extract_entity(data, "product")

    account_id = (
        account_entity.get("id")
        or product_entity.get("account_id")
    )
    if not account_id:
        return

    wp = (
        db.query(models.WorkerProfile)
        .filter(models.WorkerProfile.razorpay_account_id == account_id)
        .first()
    )
    if wp is None:
        return

    next_status: Optional[str] = None
    if event_type.endswith(".activated"):
        next_status = "activated"
    elif event_type.endswith(".under_review"):
        next_status = "under_review"
    elif event_type.endswith(".needs_clarification"):
        next_status = "needs_clarification"
    elif event_type.endswith(".rejected"):
        next_status = "rejected"
    else:
        raw_status = (
            product_entity.get("activation_status")
            or account_entity.get("status")
            or ""
        ).strip().lower()
        if raw_status in {
            "created",
            "under_review",
            "activated",
            "needs_clarification",
            "rejected",
        }:
            next_status = raw_status

    if next_status:
        wp.kyc_status = next_status
        wp.updated_at = auth_utils.utcnow()


@router.post("/webhooks/razorpay")
async def handle_razorpay_webhook(
    request: Request,
    db: Session = Depends(get_db),
    x_razorpay_signature: Optional[str] = Header(default=None, alias="X-Razorpay-Signature"),
    x_razorpay_event_id: Optional[str] = Header(default=None, alias="X-Razorpay-Event-Id"),
):
    raw_body = await request.body()
    if not verify_webhook_signature(
        raw_body=raw_body,
        signature=x_razorpay_signature or "",
    ):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid Razorpay webhook signature.",
        )

    try:
        data = json.loads(raw_body.decode("utf-8"))
    except Exception as exc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid JSON webhook body.",
        ) from exc

    event_type = (data.get("event") or "").strip()
    payload_hash = hashlib.sha256(raw_body).hexdigest()

    entity_id = (
        _extract_entity(data, "payment").get("id")
        or _extract_entity(data, "transfer").get("id")
        or _extract_entity(data, "refund").get("id")
        or _extract_entity(data, "account").get("id")
        or _extract_entity(data, "product").get("id")
        or ""
    )
    event_id = (
        (x_razorpay_event_id or "").strip()
        or f"{event_type}:{entity_id}:{data.get('created_at', payload_hash[:16])}"
    )

    existing_event = (
        db.query(models.WebhookEvent)
        .filter(models.WebhookEvent.event_id == event_id)
        .first()
    )
    if existing_event is not None:
        return {"status": "duplicate_ignored", "event_id": event_id}

    now = auth_utils.utcnow()
    db.add(
        models.WebhookEvent(
            event_id=event_id,
            event_type=event_type or "unknown",
            payload_hash=payload_hash,
            processed_at=now,
        )
    )

    if event_type.startswith("account.") or event_type.startswith("product."):
        _sync_worker_kyc_from_webhook(db, event_type, data)
    elif event_type == "payment.captured":
        payment_entity = _extract_entity(data, "payment")
        order_id = payment_entity.get("order_id")
        rzp_payment_id = payment_entity.get("id")
        payment = None
        if order_id:
            payment = (
                db.query(models.Payment)
                .filter(models.Payment.razorpay_order_id == order_id)
                .first()
            )
        elif rzp_payment_id:
            payment = (
                db.query(models.Payment)
                .filter(models.Payment.razorpay_payment_id == rzp_payment_id)
                .first()
            )
        if payment is not None:
            payment.razorpay_payment_id = rzp_payment_id or payment.razorpay_payment_id
            if payment.status in {"created", "failed"}:
                payment.status = "paid"
            payment.failure_reason = None
            payment.updated_at = now
    elif event_type == "payment.failed":
        payment_entity = _extract_entity(data, "payment")
        order_id = payment_entity.get("order_id")
        if order_id:
            payment = (
                db.query(models.Payment)
                .filter(models.Payment.razorpay_order_id == order_id)
                .first()
            )
            if payment is not None and payment.status in {"created", "failed"}:
                payment.razorpay_payment_id = (
                    payment_entity.get("id") or payment.razorpay_payment_id
                )
                payment.status = "failed"
                payment.failure_reason = (
                    payment_entity.get("error_description")
                    or payment_entity.get("error_reason")
                    or "Payment failed"
                )[:255]
                payment.updated_at = now
    elif event_type == "transfer.processed":
        transfer_entity = _extract_entity(data, "transfer")
        transfer_id = transfer_entity.get("id")
        source_payment_id = transfer_entity.get("source")
        notes = transfer_entity.get("notes") or {}
        job_id = notes.get("job_id")
        payment = None
        if transfer_id:
            payment = (
                db.query(models.Payment)
                .filter(models.Payment.razorpay_transfer_id == transfer_id)
                .first()
            )
        if payment is None and source_payment_id:
            payment = (
                db.query(models.Payment)
                .filter(models.Payment.razorpay_payment_id == source_payment_id)
                .first()
            )
        if payment is None and job_id is not None:
            try:
                payment = _get_latest_payment_for_booking(db, int(job_id))
            except ValueError:
                payment = None
        if payment is not None:
            payment.razorpay_transfer_id = transfer_id or payment.razorpay_transfer_id
            on_hold = bool(transfer_entity.get("on_hold", False))
            if payment.status not in {"released", "refunded"}:
                payment.status = "held" if on_hold else "released"
            payment.updated_at = now
    elif event_type == "transfer.failed":
        transfer_entity = _extract_entity(data, "transfer")
        transfer_id = transfer_entity.get("id")
        source_payment_id = transfer_entity.get("source")
        payment = None
        if transfer_id:
            payment = (
                db.query(models.Payment)
                .filter(models.Payment.razorpay_transfer_id == transfer_id)
                .first()
            )
        if payment is None and source_payment_id:
            payment = (
                db.query(models.Payment)
                .filter(models.Payment.razorpay_payment_id == source_payment_id)
                .first()
            )
        if payment is not None and payment.status not in {"released", "refunded"}:
            payment.status = "failed"
            error_obj = transfer_entity.get("error") or {}
            payment.failure_reason = (
                error_obj.get("description") or "Transfer failed"
            )[:255]
            payment.updated_at = now
    elif event_type == "refund.processed":
        refund_entity = _extract_entity(data, "refund")
        rzp_payment_id = refund_entity.get("payment_id")
        refund_id = refund_entity.get("id")
        if rzp_payment_id:
            payment = (
                db.query(models.Payment)
                .filter(models.Payment.razorpay_payment_id == rzp_payment_id)
                .first()
            )
            if payment is not None:
                payment.razorpay_refund_id = refund_id or payment.razorpay_refund_id
                payment.status = "refunded"
                payment.updated_at = now

    db.commit()
    return {"status": "processed", "event_id": event_id, "event": event_type}
