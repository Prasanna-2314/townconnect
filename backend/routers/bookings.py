import math
import re
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session, joinedload

from .. import auth_utils, models, schemas
from ..database import get_db
from ..razorpay_client import RazorpayRouteClient, get_razorpay_client
from .auth import get_current_user
from .payments import _get_latest_payment_for_booking, refund_booking_payment

router = APIRouter(prefix="/bookings", tags=["bookings"])

_PENDING_OR_ACTIVE_STATUSES = {"Requested", "Accepted", "OnTheWay", "Arrived"}
_ACTIVE_EXACT_STATUSES = {"Accepted", "OnTheWay", "Arrived"}
_LIVE_TRACKING_STATUSES = _ACTIVE_EXACT_STATUSES

_WORKER_TRANSITIONS = {
    "Requested": {"Accepted", "Rejected"},
    "Accepted": {"OnTheWay"},
    "OnTheWay": {"Arrived", "Completed"},
    "Arrived": {"Completed"},
}
_CUSTOMER_TRANSITIONS = {
    "Requested": {"Cancelled"},
    "Accepted": {"Cancelled"},
}


def _worker_public_phone(wp: models.WorkerProfile | None) -> str:
    if wp is None:
        return ""
    if wp.phone_public:
        return wp.phone_public
    return wp.user.phone if wp.user else ""


def _haversine_km(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    r = 6371.0
    d_lat = math.radians(lat2 - lat1)
    d_lng = math.radians(lng2 - lng1)
    a = (
        math.sin(d_lat / 2.0) ** 2
        + math.cos(math.radians(lat1))
        * math.cos(math.radians(lat2))
        * (math.sin(d_lng / 2.0) ** 2)
    )
    c = 2.0 * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))
    return r * c


def _extract_locality(address: Optional[str]) -> Optional[str]:
    if not address or not address.strip():
        return None
    parts = [p.strip() for p in address.split(",") if p.strip()]
    if not parts:
        return None
    tail = parts[-2:] if len(parts) >= 2 else parts[-1:]
    cleaned = ", ".join(tail)
    # Strip house/building numbers at the start if present
    cleaned = re.sub(r"^#?\d+[A-Za-z/-]*\s+", "", cleaned).strip()
    if not cleaned:
        cleaned = parts[-1]
    return cleaned[:120]


def _approx_area_coords(booking_id: int, lat: float, lng: float) -> tuple[float, float]:
    """Return a deterministic ~320m offset point so exact pin is hidden before acceptance."""
    angle = ((booking_id * 1.61803398875) % 1.0) * (2.0 * math.pi)
    distance_km = 0.32
    d_lat = (distance_km / 111.0) * math.sin(angle)
    cos_lat = max(0.2, math.cos(math.radians(lat)))
    d_lng = (distance_km / (111.0 * cos_lat)) * math.cos(angle)
    approx_lat = max(-89.99, min(89.99, round(lat + d_lat, 4)))
    approx_lng = max(-179.99, min(179.99, round(lng + d_lng, 4)))
    return approx_lat, approx_lng


def _effective_work_coords(booking: models.Booking) -> tuple[Optional[float], Optional[float]]:
    lat = booking.work_lat if booking.work_lat is not None else booking.customer_lat
    lng = booking.work_lng if booking.work_lng is not None else booking.customer_lng
    return lat, lng


def _effective_work_address(booking: models.Booking) -> Optional[str]:
    return booking.work_address if booking.work_address is not None else booking.service_address


def _serialize_booking_for_user(
    booking: models.Booking,
    viewer: models.User,
) -> schemas.BookingResponse:
    wp = booking.worker_profile
    worker_user = wp.user if wp else None
    customer_user = booking.customer
    live_allowed = booking.status in _LIVE_TRACKING_STATUSES

    raw_lat, raw_lng = _effective_work_coords(booking)
    raw_addr = _effective_work_address(booking)
    raw_locality = booking.work_locality or _extract_locality(raw_addr)

    worker_ref_lat = booking.worker_lat if (live_allowed and booking.worker_lat is not None) else (wp.location_lat if wp else None)
    worker_ref_lng = booking.worker_lng if (live_allowed and booking.worker_lng is not None) else (wp.location_lng if wp else None)

    dist_km: Optional[float] = None
    if (
        raw_lat is not None
        and raw_lng is not None
        and worker_ref_lat is not None
        and worker_ref_lng is not None
    ):
        dist_km = round(_haversine_km(worker_ref_lat, worker_ref_lng, raw_lat, raw_lng), 1)

    worker_live_payload: Optional[schemas.WorkerLocationPayload] = None
    if (
        live_allowed
        and booking.worker_lat is not None
        and booking.worker_lng is not None
    ):
        worker_live_payload = schemas.WorkerLocationPayload(
            lat=booking.worker_lat,
            lng=booking.worker_lng,
            heading=booking.worker_heading,
            updated_at=booking.worker_location_updated_at,
        )

    if viewer.role == "Worker" and wp is not None and wp.user_id == viewer.id:
        approx_visible = booking.status in _PENDING_OR_ACTIVE_STATUSES
        exact_visible = booking.status in _ACTIVE_EXACT_STATUSES
        approx_lat: Optional[float] = None
        approx_lng: Optional[float] = None
        if approx_visible and raw_lat is not None and raw_lng is not None:
            approx_lat, approx_lng = _approx_area_coords(booking.id, raw_lat, raw_lng)

        return schemas.BookingWorkerView(
            id=booking.id,
            customer_id=booking.customer_id,
            worker_profile_id=booking.worker_profile_id,
            worker_user_id=wp.user_id,
            customer_name=customer_user.name if customer_user else "",
            customer_phone=(
                customer_user.phone if (exact_visible and customer_user) else None
            ),
            worker_name=worker_user.name if worker_user else "",
            worker_profession=wp.profession if wp else "",
            worker_rating=wp.rating if wp else 5.0,
            service_type=booking.service_type,
            description=booking.description,
            preferred_date=booking.preferred_date,
            preferred_time=booking.preferred_time,
            service_address=raw_addr if exact_visible else None,
            work_address=raw_addr if exact_visible else None,
            work_landmark=booking.work_landmark if exact_visible else None,
            work_locality=raw_locality if approx_visible else None,
            work_lat=raw_lat if exact_visible else None,
            work_lng=raw_lng if exact_visible else None,
            work_location_updated_at=(
                booking.work_location_updated_at if exact_visible else None
            ),
            approx_lat=approx_lat,
            approx_lng=approx_lng,
            distance_km=dist_km if approx_visible else None,
            status=booking.status,
            customer_lat=raw_lat if exact_visible else None,
            customer_lng=raw_lng if exact_visible else None,
            worker_lat=booking.worker_lat if live_allowed else None,
            worker_lng=booking.worker_lng if live_allowed else None,
            worker_heading=booking.worker_heading if live_allowed else None,
            worker_location_updated_at=(
                booking.worker_location_updated_at if live_allowed else None
            ),
            worker_location=worker_live_payload,
            created_at=booking.created_at,
            updated_at=booking.updated_at,
        )

    approx_lat: Optional[float] = None
    approx_lng: Optional[float] = None
    if raw_lat is not None and raw_lng is not None:
        approx_lat, approx_lng = _approx_area_coords(booking.id, raw_lat, raw_lng)

    return schemas.BookingCustomerView(
        id=booking.id,
        customer_id=booking.customer_id,
        worker_profile_id=booking.worker_profile_id,
        worker_user_id=wp.user_id if wp else None,
        customer_name=customer_user.name if customer_user else "",
        worker_name=worker_user.name if worker_user else "",
        worker_phone=_worker_public_phone(wp),
        worker_profession=wp.profession if wp else "",
        worker_rating=wp.rating if wp else 5.0,
        worker_base_lat=wp.location_lat if wp else None,
        worker_base_lng=wp.location_lng if wp else None,
        service_type=booking.service_type,
        description=booking.description,
        preferred_date=booking.preferred_date,
        preferred_time=booking.preferred_time,
        service_address=raw_addr,
        work_address=raw_addr,
        work_landmark=booking.work_landmark,
        work_locality=raw_locality,
        work_lat=raw_lat,
        work_lng=raw_lng,
        work_location_updated_at=booking.work_location_updated_at,
        approx_lat=approx_lat,
        approx_lng=approx_lng,
        distance_km=dist_km,
        status=booking.status,
        customer_lat=raw_lat,
        customer_lng=raw_lng,
        worker_lat=booking.worker_lat if live_allowed else None,
        worker_lng=booking.worker_lng if live_allowed else None,
        worker_heading=booking.worker_heading if live_allowed else None,
        worker_location_updated_at=(
            booking.worker_location_updated_at if live_allowed else None
        ),
        worker_location=worker_live_payload,
        created_at=booking.created_at,
        updated_at=booking.updated_at,
    )


def _serialize_tracking_for_user(
    booking: models.Booking,
    viewer: models.User,
) -> schemas.BookingTrackingResponse:
    wp = booking.worker_profile
    is_worker = wp is not None and wp.user_id == viewer.id and viewer.role == "Worker"
    live_allowed = booking.status in _LIVE_TRACKING_STATUSES

    raw_lat, raw_lng = _effective_work_coords(booking)
    raw_addr = _effective_work_address(booking)
    raw_locality = booking.work_locality or _extract_locality(raw_addr)

    worker_ref_lat = booking.worker_lat if (live_allowed and booking.worker_lat is not None) else (wp.location_lat if wp else None)
    worker_ref_lng = booking.worker_lng if (live_allowed and booking.worker_lng is not None) else (wp.location_lng if wp else None)
    dist_km: Optional[float] = None
    if (
        raw_lat is not None
        and raw_lng is not None
        and worker_ref_lat is not None
        and worker_ref_lng is not None
    ):
        dist_km = round(_haversine_km(worker_ref_lat, worker_ref_lng, raw_lat, raw_lng), 1)

    worker_live_payload: Optional[schemas.WorkerLocationPayload] = None
    if (
        live_allowed
        and booking.worker_lat is not None
        and booking.worker_lng is not None
    ):
        worker_live_payload = schemas.WorkerLocationPayload(
            lat=booking.worker_lat,
            lng=booking.worker_lng,
            heading=booking.worker_heading,
            updated_at=booking.worker_location_updated_at,
        )

    if is_worker:
        approx_visible = booking.status in _PENDING_OR_ACTIVE_STATUSES
        exact_visible = booking.status in _ACTIVE_EXACT_STATUSES
        approx_lat: Optional[float] = None
        approx_lng: Optional[float] = None
        if approx_visible and raw_lat is not None and raw_lng is not None:
            approx_lat, approx_lng = _approx_area_coords(booking.id, raw_lat, raw_lng)
        return schemas.BookingTrackingResponse(
            booking_id=booking.id,
            status=booking.status,
            worker_user_id=wp.user_id,
            worker_name=wp.user.name if wp.user else "",
            worker_profession=wp.profession,
            worker_phone=None,
            worker_lat=booking.worker_lat if live_allowed else None,
            worker_lng=booking.worker_lng if live_allowed else None,
            worker_heading=booking.worker_heading if live_allowed else None,
            worker_location_updated_at=(
                booking.worker_location_updated_at if live_allowed else None
            ),
            worker_location=worker_live_payload,
            worker_base_lat=wp.location_lat,
            worker_base_lng=wp.location_lng,
            customer_lat=raw_lat if exact_visible else None,
            customer_lng=raw_lng if exact_visible else None,
            work_lat=raw_lat if exact_visible else None,
            work_lng=raw_lng if exact_visible else None,
            work_address=raw_addr if exact_visible else None,
            work_landmark=booking.work_landmark if exact_visible else None,
            work_locality=raw_locality if approx_visible else None,
            work_location_updated_at=(
                booking.work_location_updated_at if exact_visible else None
            ),
            approx_lat=approx_lat,
            approx_lng=approx_lng,
            distance_km=dist_km if approx_visible else None,
            updated_at=booking.updated_at,
        )

    approx_lat: Optional[float] = None
    approx_lng: Optional[float] = None
    if raw_lat is not None and raw_lng is not None:
        approx_lat, approx_lng = _approx_area_coords(booking.id, raw_lat, raw_lng)
    return schemas.BookingTrackingResponse(
        booking_id=booking.id,
        status=booking.status,
        worker_user_id=wp.user_id if wp else None,
        worker_name=wp.user.name if wp and wp.user else "",
        worker_profession=wp.profession if wp else "",
        worker_phone=_worker_public_phone(wp),
        worker_lat=booking.worker_lat if live_allowed else None,
        worker_lng=booking.worker_lng if live_allowed else None,
        worker_heading=booking.worker_heading if live_allowed else None,
        worker_location_updated_at=(
            booking.worker_location_updated_at if live_allowed else None
        ),
        worker_location=worker_live_payload,
        worker_base_lat=wp.location_lat if wp else None,
        worker_base_lng=wp.location_lng if wp else None,
        customer_lat=raw_lat,
        customer_lng=raw_lng,
        work_lat=raw_lat,
        work_lng=raw_lng,
        work_address=raw_addr,
        work_landmark=booking.work_landmark,
        work_locality=raw_locality,
        work_location_updated_at=booking.work_location_updated_at,
        approx_lat=approx_lat,
        approx_lng=approx_lng,
        distance_km=dist_km,
        updated_at=booking.updated_at,
    )


def _get_booking_or_404(db: Session, booking_id: int) -> models.Booking:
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
            detail="Booking not found.",
        )
    return booking


@router.post("", response_model=schemas.BookingResponse, status_code=status.HTTP_201_CREATED)
@router.post("/", response_model=schemas.BookingResponse, status_code=status.HTTP_201_CREATED, include_in_schema=False)
def create_booking(
    payload: schemas.BookingCreateRequest,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    if current_user.role != "Customer":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only Customer accounts can create service bookings.",
        )

    worker_profile = (
        db.query(models.WorkerProfile)
        .options(joinedload(models.WorkerProfile.user))
        .filter(models.WorkerProfile.id == payload.worker_profile_id)
        .first()
    )
    if worker_profile is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Selected worker profile not found.",
        )

    now = auth_utils.utcnow()
    # Store only the customer-chosen fixed work location (never customer live GPS).
    booking = models.Booking(
        customer_id=current_user.id,
        worker_profile_id=worker_profile.id,
        service_type=payload.service_type,
        description=payload.description,
        preferred_date=payload.preferred_date,
        preferred_time=payload.preferred_time,
        service_address=payload.work_address,
        work_address=payload.work_address,
        work_landmark=payload.work_landmark,
        work_locality=_extract_locality(payload.work_address),
        work_lat=payload.work_lat,
        work_lng=payload.work_lng,
        customer_lat=payload.work_lat,
        customer_lng=payload.work_lng,
        worker_lat=None,
        worker_lng=None,
        created_at=now,
        updated_at=now,
    )
    db.add(booking)
    db.commit()
    db.refresh(booking)
    booking = _get_booking_or_404(db, booking.id)
    return _serialize_booking_for_user(booking, current_user)


@router.get("/mine", response_model=List[schemas.BookingResponse])
def get_my_bookings(
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    base_query = db.query(models.Booking).options(
        joinedload(models.Booking.customer),
        joinedload(models.Booking.worker_profile).joinedload(models.WorkerProfile.user),
    )
    if current_user.role == "Worker":
        profile = (
            db.query(models.WorkerProfile)
            .filter(models.WorkerProfile.user_id == current_user.id)
            .first()
        )
        if profile is None:
            return []
        rows = (
            base_query.filter(models.Booking.worker_profile_id == profile.id)
            .order_by(models.Booking.created_at.desc(), models.Booking.id.desc())
            .all()
        )
        return [_serialize_booking_for_user(b, current_user) for b in rows]

    rows = (
        base_query.filter(models.Booking.customer_id == current_user.id)
        .order_by(models.Booking.created_at.desc(), models.Booking.id.desc())
        .all()
    )
    return [_serialize_booking_for_user(b, current_user) for b in rows]


@router.patch("/{booking_id}/work-location", response_model=schemas.BookingResponse)
def update_booking_work_location(
    booking_id: int,
    payload: schemas.BookingWorkLocationUpdateRequest,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    booking = _get_booking_or_404(db, booking_id)
    if current_user.role != "Customer" or booking.customer_id != current_user.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only the customer who created this booking can edit its work location.",
        )

    if booking.status not in _PENDING_OR_ACTIVE_STATUSES:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Cannot update work location once booking is '{booking.status}'.",
        )

    now = auth_utils.utcnow()
    booking.work_lat = payload.work_lat
    booking.work_lng = payload.work_lng
    booking.work_address = payload.work_address
    booking.work_landmark = payload.work_landmark
    booking.work_locality = _extract_locality(payload.work_address)
    booking.customer_lat = payload.work_lat
    booking.customer_lng = payload.work_lng
    booking.service_address = payload.work_address
    booking.work_location_updated_at = now
    booking.updated_at = now
    db.commit()
    db.refresh(booking)
    return _serialize_booking_for_user(_get_booking_or_404(db, booking.id), current_user)


@router.patch("/{booking_id}/status", response_model=schemas.BookingResponse)
def update_booking_status(
    booking_id: int,
    payload: schemas.BookingStatusUpdateRequest,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
    rzp: RazorpayRouteClient = Depends(get_razorpay_client),
):
    booking = _get_booking_or_404(db, booking_id)
    is_customer = booking.customer_id == current_user.id
    is_worker = (
        booking.worker_profile is not None
        and booking.worker_profile.user_id == current_user.id
    )

    if not (is_customer or is_worker):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="You do not have permission to update this booking.",
        )

    if current_user.role == "Worker" and is_worker:
        if payload.status == "Cancelled":
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Only the customer can cancel a booking.",
            )
        allowed = _WORKER_TRANSITIONS.get(booking.status, set())
    elif current_user.role == "Customer" and is_customer:
        if payload.status != "Cancelled":
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Only the assigned worker can update booking progress.",
            )
        allowed = _CUSTOMER_TRANSITIONS.get(booking.status, set())
    else:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Role mismatch for booking update.",
        )

    if payload.status not in allowed:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Cannot transition booking from '{booking.status}' to '{payload.status}'.",
        )

    if payload.status == "Accepted" and booking.worker_profile is not None:
        if (booking.worker_profile.kyc_status or "not_submitted") != "activated":
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=(
                    "Complete and activate your Payout KYC before accepting jobs "
                    f"(current status: {booking.worker_profile.kyc_status or 'not_submitted'})."
                ),
            )

    now = auth_utils.utcnow()
    booking.status = payload.status
    booking.updated_at = now

    if payload.status == "Accepted" and booking.worker_profile is not None:
        if booking.worker_lat is None:
            booking.worker_lat = booking.worker_profile.location_lat
        if booking.worker_lng is None:
            booking.worker_lng = booking.worker_profile.location_lng
    elif payload.status in {"Rejected", "Cancelled", "Completed"}:
        # Clear live coordinates once the booking finishes or is rejected/cancelled.
        booking.worker_lat = None
        booking.worker_lng = None
        booking.worker_heading = None
        booking.worker_location_updated_at = None

    if payload.status == "Completed":
        booking.completed_at = now
        if booking.worker_profile is not None:
            booking.worker_profile.completed_jobs = (
                booking.worker_profile.completed_jobs or 0
            ) + 1

    if payload.status == "Cancelled":
        existing_payment = _get_latest_payment_for_booking(db, booking.id)
        if (
            existing_payment is not None
            and existing_payment.status in {"paid", "held"}
            and existing_payment.razorpay_payment_id
        ):
            refund_booking_payment(
                db,
                booking,
                existing_payment,
                rzp,
                reason=f"Customer cancelled job #{booking.id}",
            )

    db.commit()
    db.refresh(booking)
    return _serialize_booking_for_user(_get_booking_or_404(db, booking.id), current_user)


@router.patch("/{booking_id}/location", response_model=schemas.BookingTrackingResponse)
def update_booking_worker_location(
    booking_id: int,
    payload: schemas.BookingLocationUpdateRequest,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    booking = _get_booking_or_404(db, booking_id)
    is_assigned_worker = (
        current_user.role == "Worker"
        and booking.worker_profile is not None
        and booking.worker_profile.user_id == current_user.id
    )
    if not is_assigned_worker:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only the assigned worker can update live trip location.",
        )

    if booking.status not in _LIVE_TRACKING_STATUSES:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Live location can only be updated while booking is Accepted, OnTheWay, or Arrived.",
        )

    now = auth_utils.utcnow()
    booking.worker_lat = payload.worker_lat
    booking.worker_lng = payload.worker_lng
    booking.worker_heading = payload.worker_heading
    booking.worker_location_updated_at = now
    booking.updated_at = now
    db.commit()
    db.refresh(booking)
    return _serialize_tracking_for_user(booking, current_user)


@router.get("/{booking_id}/tracking", response_model=schemas.BookingTrackingResponse)
def get_booking_tracking(
    booking_id: int,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    booking = _get_booking_or_404(db, booking_id)
    is_customer = booking.customer_id == current_user.id
    is_worker = (
        booking.worker_profile is not None
        and booking.worker_profile.user_id == current_user.id
    )
    if not (is_customer or is_worker):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="You do not have permission to track this booking.",
        )
    return _serialize_tracking_for_user(booking, current_user)
