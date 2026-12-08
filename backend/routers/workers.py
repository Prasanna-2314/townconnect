from typing import List, Optional
from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from .. import models, schemas
from ..database import get_db
from .auth import get_current_user

router = APIRouter(prefix="/workers", tags=["workers"])


@router.get("/", response_model=List[schemas.WorkerProfileResponse])
def get_workers(
    skip: int = 0,
    limit: int = 10,
    category: Optional[str] = None,
    db: Session = Depends(get_db),
    _current_user: models.User = Depends(get_current_user),
):
    query = db.query(models.WorkerProfile)
    if category:
        query = query.filter(models.WorkerProfile.profession == category)
    return query.offset(skip).limit(limit).all()


@router.post("/profile", response_model=schemas.WorkerProfileResponse)
def create_worker_profile(
    profile: schemas.WorkerProfileCreate,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    new_profile = models.WorkerProfile(
        user_id=current_user.id,
        profession=profile.profession,
        starting_price=profile.starting_price,
    )
    db.add(new_profile)
    db.commit()
    db.refresh(new_profile)
    return new_profile
