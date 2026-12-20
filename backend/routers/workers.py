from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy import func, or_
from sqlalchemy.orm import Session, joinedload

from .. import auth_utils, models, schemas
from ..database import get_db
from ..razorpay_client import (
    RazorpayApiError,
    RazorpayRouteClient,
    get_razorpay_client,
    map_razorpay_error_to_http,
)
from .auth import get_current_user
from .payments import _serialize_payment

router = APIRouter(prefix="/workers", tags=["workers"])


def _require_worker(current_user: models.User) -> models.User:
    if current_user.role != "Worker":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only Worker accounts can manage a work profile.",
        )
    return current_user


def _serialize_worker_profile(profile: models.WorkerProfile) -> schemas.WorkerProfileResponse:
    public_phone = profile.phone_public or (profile.user.phone if profile.user else "")
    return schemas.WorkerProfileResponse(
        id=profile.id,
        user_id=profile.user_id,
        worker_name=profile.user.name if profile.user else "",
        worker_phone=public_phone,
        profession=profile.profession,
        bio=profile.bio or "",
        skills=profile.skills or "",
        experience_years=profile.experience_years or 0,
        service_area=profile.service_area or "",
        service_radius_km=profile.service_radius_km or 5,
        languages=profile.languages or "",
        rating=profile.rating or 5.0,
        completed_jobs=profile.completed_jobs or 0,
        starting_price=profile.starting_price or 0.0,
        is_available=bool(profile.is_available),
        phone_public=profile.phone_public,
        location_lat=profile.location_lat,
        location_lng=profile.location_lng,
        razorpay_account_id=profile.razorpay_account_id,
        kyc_status=profile.kyc_status or "not_submitted",
        payout_method=profile.payout_method,
        payout_account_last4=profile.payout_account_last4,
        payout_ifsc=profile.payout_ifsc,
        payout_upi_id=profile.payout_upi_id,
        payout_business_type=profile.payout_business_type or "individual",
        payout_beneficiary_name=profile.payout_beneficiary_name,
        payout_kyc_notes=profile.payout_kyc_notes,
        updated_at=profile.updated_at,
    )


def _upsert_worker_profile(
    db: Session,
    user: models.User,
    payload: schemas.WorkerProfileUpsertRequest,
) -> models.WorkerProfile:
    profile = (
        db.query(models.WorkerProfile)
        .filter(models.WorkerProfile.user_id == user.id)
        .first()
    )
    now = auth_utils.utcnow()
    if profile is None:
        profile = models.WorkerProfile(
            user_id=user.id,
            profession=payload.profession,
            starting_price=payload.starting_price,
            experience_years=payload.experience_years,
            bio=payload.bio,
            skills=payload.skills,
            service_area=payload.service_area,
            service_radius_km=payload.service_radius_km,
            languages=payload.languages,
            is_available=payload.is_available,
            phone_public=payload.phone_public,
            location_lat=payload.location_lat,
            location_lng=payload.location_lng,
            updated_at=now,
        )
        db.add(profile)
    else:
        profile.profession = payload.profession
        profile.starting_price = payload.starting_price
        profile.experience_years = payload.experience_years
        profile.bio = payload.bio
        profile.skills = payload.skills
        profile.service_area = payload.service_area
        profile.service_radius_km = payload.service_radius_km
        profile.languages = payload.languages
        profile.is_available = payload.is_available
        if payload.phone_public is not None:
            profile.phone_public = payload.phone_public
        if payload.location_lat is not None:
            profile.location_lat = payload.location_lat
        if payload.location_lng is not None:
            profile.location_lng = payload.location_lng
        profile.updated_at = now

    db.commit()
    db.refresh(profile)
    return profile


@router.get("/me", response_model=schemas.WorkerProfileResponse)
def get_my_worker_profile(
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    _require_worker(current_user)
    profile = (
        db.query(models.WorkerProfile)
        .options(joinedload(models.WorkerProfile.user))
        .filter(models.WorkerProfile.user_id == current_user.id)
        .first()
    )
    if profile is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Work profile not created yet.",
        )
    return _serialize_worker_profile(profile)


@router.put("/me", response_model=schemas.WorkerProfileResponse)
def upsert_my_worker_profile(
    payload: schemas.WorkerProfileUpsertRequest,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    _require_worker(current_user)
    profile = _upsert_worker_profile(db, current_user, payload)
    return _serialize_worker_profile(profile)


@router.patch("/me/availability", response_model=schemas.WorkerProfileResponse)
def update_my_availability(
    payload: schemas.WorkerAvailabilityUpdate,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    _require_worker(current_user)
    profile = (
        db.query(models.WorkerProfile)
        .options(joinedload(models.WorkerProfile.user))
        .filter(models.WorkerProfile.user_id == current_user.id)
        .first()
    )
    if profile is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Please save your work profile before toggling availability.",
        )
    profile.is_available = payload.is_available
    if payload.location_lat is not None:
        profile.location_lat = payload.location_lat
    if payload.location_lng is not None:
        profile.location_lng = payload.location_lng
    profile.updated_at = auth_utils.utcnow()
    db.commit()
    db.refresh(profile)
    return _serialize_worker_profile(profile)


@router.get("/", response_model=List[schemas.WorkerProfileResponse])
def get_workers(
    skip: int = Query(default=0, ge=0),
    limit: int = Query(default=50, ge=1, le=100),
    category: Optional[str] = None,
    search: Optional[str] = None,
    is_available: Optional[bool] = None,
    db: Session = Depends(get_db),
    _current_user: models.User = Depends(get_current_user),
):
    query = (
        db.query(models.WorkerProfile)
        .join(models.User, models.WorkerProfile.user_id == models.User.id)
        .options(joinedload(models.WorkerProfile.user))
        .filter(func.trim(models.WorkerProfile.profession) != "")
    )
    if category:
        cat = category.strip().lower()
        cat_aliases = {
            "plumbing": "plumb",
            "electrical": "electr",
            "painting": "paint",
            "handyman": "carpenter",
            "yard & lawn": "agricult",
        }
        term = cat_aliases.get(cat, cat)
        query = query.filter(
            or_(
                models.WorkerProfile.profession.ilike(f"%{cat}%"),
                models.WorkerProfile.profession.ilike(f"%{term}%"),
                models.WorkerProfile.skills.ilike(f"%{cat}%"),
            )
        )
    if is_available is not None:
        query = query.filter(models.WorkerProfile.is_available.is_(is_available))
    if search and search.strip():
        pattern = f"%{search.strip()}%"
        query = query.filter(
            or_(
                models.User.name.ilike(pattern),
                models.WorkerProfile.profession.ilike(pattern),
                models.WorkerProfile.skills.ilike(pattern),
                models.WorkerProfile.bio.ilike(pattern),
                models.WorkerProfile.service_area.ilike(pattern),
            )
        )

    profiles = (
        query.order_by(models.WorkerProfile.is_available.desc(), models.WorkerProfile.rating.desc())
        .offset(skip)
        .limit(limit)
        .all()
    )
    return [_serialize_worker_profile(p) for p in profiles]


@router.post("/profile", response_model=schemas.WorkerProfileResponse)
def create_or_update_worker_profile_compat(
    profile: schemas.WorkerProfileCreate,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    """Legacy endpoint kept compatible without creating duplicate rows."""
    _require_worker(current_user)
    upserted = _upsert_worker_profile(
        db,
        current_user,
        schemas.WorkerProfileUpsertRequest(
            profession=profile.profession,
            starting_price=profile.starting_price,
        ),
    )
    return _serialize_worker_profile(upserted)


@router.post("/payout-account", response_model=schemas.WorkerProfileResponse)
def setup_worker_payout_account(
    payload: schemas.PayoutAccountCreateRequest,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
    rzp: RazorpayRouteClient = Depends(get_razorpay_client),
):
    _require_worker(current_user)
    profile = (
        db.query(models.WorkerProfile)
        .options(joinedload(models.WorkerProfile.user))
        .filter(models.WorkerProfile.user_id == current_user.id)
        .first()
    )
    if profile is None:
        profile = models.WorkerProfile(
            user_id=current_user.id,
            profession="Other",
            starting_price=0.0,
            updated_at=auth_utils.utcnow(),
        )
        db.add(profile)
        db.commit()
        db.refresh(profile)

    try:
        account_resp = rzp.create_linked_account(
            reference_id=f"worker_{current_user.id}",
            email=payload.email,
            phone=payload.phone,
            legal_business_name=payload.full_name,
            business_type=payload.business_type,
            contact_name=payload.full_name,
        )
        account_id = account_resp["id"]

        stakeholder_resp = rzp.create_stakeholder(
            account_id=account_id,
            name=payload.full_name,
            email=payload.email,
            phone=payload.phone,
            pan=payload.pan,
        )
        product_resp = rzp.request_and_configure_route_product(
            account_id=account_id,
            beneficiary_name=payload.full_name,
            bank_account_number=payload.bank_account_number,
            ifsc_code=payload.ifsc_code,
            upi_id=payload.upi_id,
        )
    except RazorpayApiError as exc:
        raise map_razorpay_error_to_http(exc) from exc

    raw_kyc = (
        (product_resp.get("activation_status") or account_resp.get("status") or "created")
        .strip()
        .lower()
    )
    if raw_kyc not in {
        "created",
        "under_review",
        "activated",
        "needs_clarification",
        "rejected",
    }:
        raw_kyc = "created"

    # Never store the full bank account number or PAN; keep only last 4 digits / masked UPI.
    if payload.bank_account_number:
        payout_method = "bank"
        last4 = payload.bank_account_number[-4:]
    else:
        payout_method = "upi"
        last4 = payload.upi_id

    profile.razorpay_account_id = account_id
    profile.razorpay_stakeholder_id = stakeholder_resp.get("id")
    profile.razorpay_product_id = product_resp.get("id")
    profile.kyc_status = raw_kyc
    profile.payout_method = payout_method
    profile.payout_account_last4 = last4
    profile.payout_ifsc = payload.ifsc_code
    profile.payout_upi_id = payload.upi_id
    profile.payout_business_type = payload.business_type
    profile.payout_beneficiary_name = payload.full_name
    profile.updated_at = auth_utils.utcnow()
    db.commit()
    db.refresh(profile)
    profile = (
        db.query(models.WorkerProfile)
        .options(joinedload(models.WorkerProfile.user))
        .filter(models.WorkerProfile.id == profile.id)
        .first()
    )
    return _serialize_worker_profile(profile)


@router.get("/me/earnings", response_model=schemas.WorkerEarningsResponse)
def get_my_worker_earnings(
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    _require_worker(current_user)
    profile = (
        db.query(models.WorkerProfile)
        .filter(models.WorkerProfile.user_id == current_user.id)
        .first()
    )
    if profile is None:
        return schemas.WorkerEarningsResponse(
            kyc_status="not_submitted",
            total_earned_paise=0,
            pending_held_paise=0,
            released_paise=0,
            total_commission_paise=0,
            transactions=[],
        )

    rows = (
        db.query(models.Payment)
        .options(
            joinedload(models.Payment.booking).joinedload(models.Booking.customer),
            joinedload(models.Payment.customer),
        )
        .filter(models.Payment.worker_profile_id == profile.id)
        .order_by(models.Payment.created_at.desc(), models.Payment.id.desc())
        .all()
    )

    total_earned = sum(
        p.worker_amount_paise for p in rows if p.status in {"paid", "held", "released"}
    )
    pending_held = sum(
        p.worker_amount_paise for p in rows if p.status in {"paid", "held"}
    )
    released = sum(p.worker_amount_paise for p in rows if p.status == "released")
    total_commission = sum(
        p.commission_paise for p in rows if p.status in {"paid", "held", "released"}
    )

    return schemas.WorkerEarningsResponse(
        kyc_status=profile.kyc_status or "not_submitted",
        razorpay_account_id=profile.razorpay_account_id,
        payout_account_last4=profile.payout_account_last4,
        total_earned_paise=total_earned,
        pending_held_paise=pending_held,
        released_paise=released,
        total_commission_paise=total_commission,
        transactions=[_serialize_payment(p) for p in rows],
    )
