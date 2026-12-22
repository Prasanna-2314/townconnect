from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException, status
from fastapi.responses import FileResponse
from sqlalchemy.orm import Session

from .. import auth_utils, models, schemas
from ..database import get_db
from .auth import get_current_user

router = APIRouter(prefix="/api", tags=["app-version"])

_APK_RELEASE_PATH = (
    Path(__file__).resolve().parent.parent.parent
    / "build"
    / "app"
    / "outputs"
    / "flutter-apk"
    / "app-release.apk"
)


def _get_or_create_version_config(db: Session) -> models.AppVersionConfig:
    config = (
        db.query(models.AppVersionConfig)
        .filter(models.AppVersionConfig.id == 1)
        .first()
    )
    if config is None:
        config = models.AppVersionConfig(
            id=1,
            latest_version="1.0.0",
            min_required_version="1.0.0",
            apk_url="",
            release_notes="",
            updated_at=auth_utils.utcnow(),
        )
        db.add(config)
        db.commit()
        db.refresh(config)
    return config


@router.get("/app-version", response_model=schemas.AppVersionResponse)
def get_app_version(db: Session = Depends(get_db)):
    return _get_or_create_version_config(db)


@router.put("/app-version", response_model=schemas.AppVersionResponse)
@router.post("/app-version", response_model=schemas.AppVersionResponse, include_in_schema=False)
def update_app_version(
    payload: schemas.AppVersionUpdateRequest,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    if current_user.role != "Admin":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only Admin users can update app version configuration.",
        )

    config = _get_or_create_version_config(db)
    config.latest_version = payload.latest_version
    config.min_required_version = payload.min_required_version
    config.apk_url = payload.apk_url
    config.release_notes = payload.release_notes
    config.updated_at = auth_utils.utcnow()
    db.commit()
    db.refresh(config)
    return config


@router.get("/app-release.apk")
def download_release_apk():
    if not _APK_RELEASE_PATH.is_file():
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Release APK not built on server yet.",
        )
    return FileResponse(
        path=_APK_RELEASE_PATH,
        media_type="application/vnd.android.package-archive",
        filename="townconnect-release.apk",
    )
