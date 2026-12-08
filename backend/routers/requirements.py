from typing import List
from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from .. import models, schemas
from ..database import get_db
from .auth import get_current_user

router = APIRouter(prefix="/requirements", tags=["requirements"])


@router.get("/", response_model=List[schemas.RequirementResponse])
def get_requirements(
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    return (
        db.query(models.Requirement)
        .filter(models.Requirement.customer_id == current_user.id)
        .all()
    )


@router.post("/", response_model=schemas.RequirementResponse)
def create_requirement(
    requirement: schemas.RequirementCreate,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    new_req = models.Requirement(
        customer_id=current_user.id,
        service_category=requirement.service_category,
        description=requirement.description,
        date=requirement.date,
        time=requirement.time,
        budget=requirement.budget,
        status="Open",
    )
    db.add(new_req)
    db.commit()
    db.refresh(new_req)
    return new_req
