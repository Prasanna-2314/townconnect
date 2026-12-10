from typing import List

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session, joinedload

from .. import auth_utils, models, schemas
from ..database import get_db
from .auth import get_current_user

router = APIRouter(prefix="/bookings", tags=["bookings"])

_ACTIVE_CONTACT_STATUSES = {"Requested", "Accepted", "OnTheWay", "Arrived"}
_LIVE_TRACKING_STATUSES = {"Accepted", "OnTheWay", "Arrived"}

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


def _serialize_booking_for_user(
    booking: models.Booking,
    viewer: models.User,
) -> schemas.BookingResponse:
    wp = booking.worker_profile
    worker_user = wp.user if wp else None
    customer_user = booking.customer
    live_allowed = booking.status in _LIVE_TRACKING_STATUSES

    if viewer.role == "Worker" and wp is not None and wp.user_id == viewer.id:
        contact_visible = booking.status in _ACTIVE_CONTACT_STATUSES
        return schemas.BookingWorkerView(
            id=booking.id,
            customer_id=booking.customer_id,
            worker_profile_id=booking.worker_profile_id,
            worker_user_id=wp.user_id,
            customer_name=customer_user.name if customer_user else "",
            customer_phone=(
                customer_user.phone if (contact_visible and customer_user) else None
            ),
            worker_name=worker_user.name if worker_user else "",
            worker_profession=wp.profession if wp else "",
            worker_rating=wp.rating if wp else 5.0,
            service_type=booking.service_type,
            description=booking.description,
            preferred_date=booking.preferred_date,
            preferred_time=booking.preferred_time,
            service_address=booking.service_address if contact_visible else None,
            status=booking.status,
            customer_lat=booking.customer_lat if contact_visible else None,
            customer_lng=booking.customer_lng if contact_visible else None,
            worker_lat=booking.worker_lat if live_allowed else None,
            worker_lng=booking.worker_lng if live_allowed else None,
            created_at=booking.created_at,
            updated_at=booking.updated_at,
        )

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
        service_address=booking.service_address,
        status=booking.status,
        customer_lat=booking.customer_lat,
        customer_lng=booking.customer_lng,
        worker_lat=booking.worker_lat if live_allowed else None,
        worker_lng=booking.worker_lng if live_allowed else None,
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

    if is_worker:
        contact_visible = booking.status in _ACTIVE_CONTACT_STATUSES
        return schemas.BookingTrackingResponse(
            booking_id=booking.id,
            status=booking.status,
            worker_user_id=wp.user_id,
            worker_name=wp.user.name if wp.user else "",
            worker_profession=wp.profession,
            worker_phone=None,
            worker_lat=booking.worker_lat if live_allowed else None,
            worker_lng=booking.worker_lng if live_allowed else None,
            worker_base_lat=wp.location_lat,
            worker_base_lng=wp.location_lng,
            customer_lat=booking.customer_lat if contact_visible else None,
            customer_lng=booking.customer_lng if contact_visible else None,
            updated_at=booking.updated_at,
        )

    return schemas.BookingTrackingResponse(
        booking_id=booking.id,
        status=booking.status,
        worker_user_id=wp.user_id if wp else None,
        worker_name=wp.user.name if wp and wp.user else "",
        worker_profession=wp.profession if wp else "",
        worker_phone=_worker_public_phone(wp),
        worker_lat=booking.worker_lat if live_allowed else None,
        worker_lng=booking.worker_lng if live_allowed else None,
        worker_base_lat=wp.location_lat if wp else None,
        worker_base_lng=wp.location_lng if wp else None,
        customer_lat=booking.customer_lat,
        customer_lng=booking.customer_lng,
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
    # Keep live worker coordinates unset until the worker accepts the booking.
    booking = models.Booking(
        customer_id=current_user.id,
        worker_profile_id=worker_profile.id,
        service_type=payload.service_type,
        description=payload.description,
        preferred_date=payload.preferred_date,
        preferred_time=payload.preferred_time,
        service_address=payload.service_address,
        status="Requested",
        customer_lat=payload.customer_lat,
        customer_lng=payload.customer_lng,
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


@router.patch("/{booking_id}/status", response_model=schemas.BookingResponse)
def update_booking_status(
    booking_id: int,
    payload: schemas.BookingStatusUpdateRequest,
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

    booking.status = payload.status
    booking.updated_at = auth_utils.utcnow()

    if payload.status == "Accepted" and booking.worker_profile is not None:
        if booking.worker_lat is None:
            booking.worker_lat = booking.worker_profile.location_lat
        if booking.worker_lng is None:
            booking.worker_lng = booking.worker_profile.location_lng
    elif payload.status in {"Rejected", "Cancelled", "Completed"}:
        # Clear live coordinates once the booking finishes or is rejected/cancelled.
        booking.worker_lat = None
        booking.worker_lng = None

    if payload.status == "Completed" and booking.worker_profile is not None:
        booking.worker_profile.completed_jobs = (
            booking.worker_profile.completed_jobs or 0
        ) + 1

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
    booking.updated_at = now
    booking.worker_profile.location_lat = payload.worker_lat
    booking.worker_profile.location_lng = payload.worker_lng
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
