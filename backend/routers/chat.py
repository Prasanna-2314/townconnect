from pathlib import Path
from typing import List, Optional
import uuid

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, UploadFile, status
from fastapi.responses import FileResponse
from sqlalchemy.orm import Session, joinedload

from .. import auth_utils, models, schemas
from ..database import get_db
from ..services.rate_limiter import rate_limit
from .auth import get_current_user

router = APIRouter(prefix="/chat", tags=["chat"])

VOICE_UPLOAD_DIR = Path(__file__).resolve().parent.parent / "uploads" / "voice"
MAX_VOICE_BYTES = 5 * 1024 * 1024  # 5 MB
MAX_VOICE_DURATION_SEC = 120

_ALLOWED_VOICE_MIME_TO_EXT = {
    "audio/webm": "webm",
    "audio/ogg": "ogg",
    "audio/mp4": "m4a",
    "audio/mpeg": "mp3",
    "audio/wav": "wav",
    "audio/aac": "aac",
}
_EXT_TO_MIME = {ext: mime for mime, ext in _ALLOWED_VOICE_MIME_TO_EXT.items()}


def _ensure_voice_dir() -> Path:
    VOICE_UPLOAD_DIR.mkdir(parents=True, exist_ok=True)
    return VOICE_UPLOAD_DIR


def _is_participant(conv: models.Conversation, user_id: int) -> bool:
    return conv.customer_id == user_id or conv.worker_user_id == user_id


def _get_conversation_or_403(
    db: Session,
    conversation_id: int,
    current_user: models.User,
) -> models.Conversation:
    conv = (
        db.query(models.Conversation)
        .options(
            joinedload(models.Conversation.customer),
            joinedload(models.Conversation.worker_user),
        )
        .filter(models.Conversation.id == conversation_id)
        .first()
    )
    if conv is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Conversation not found.",
        )
    if not _is_participant(conv, current_user.id):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="You are not a participant in this conversation.",
        )
    return conv


def _format_duration_label(seconds: Optional[int]) -> str:
    sec = max(0, seconds or 0)
    mins = sec // 60
    rem = sec % 60
    return f"{mins}:{rem:02d}"


def _serialize_message(msg: models.Message) -> schemas.ChatMessageResponse:
    audio_url = f"/chat/voice/{msg.id}" if msg.type == "voice" else None
    return schemas.ChatMessageResponse(
        id=msg.id,
        conversation_id=msg.conversation_id,
        sender_id=msg.sender_id,
        type=msg.type,
        text=msg.text,
        audio_url=audio_url,
        audio_duration_sec=msg.audio_duration_sec,
        created_at=msg.created_at,
        read_at=msg.read_at,
    )


def _serialize_conversation(
    db: Session,
    conv: models.Conversation,
    viewer: models.User,
) -> schemas.ConversationResponse:
    if viewer.id == conv.customer_id:
        other_user = conv.worker_user
        other_id = conv.worker_user_id
    else:
        other_user = conv.customer
        other_id = conv.customer_id

    latest_msg = (
        db.query(models.Message)
        .filter(models.Message.conversation_id == conv.id)
        .order_by(models.Message.id.desc())
        .first()
    )
    unread_count = (
        db.query(models.Message)
        .filter(
            models.Message.conversation_id == conv.id,
            models.Message.sender_id != viewer.id,
            models.Message.read_at.is_(None),
        )
        .count()
    )

    preview: Optional[str] = None
    last_type: Optional[str] = None
    if latest_msg is not None:
        last_type = latest_msg.type
        if latest_msg.type == "voice":
            preview = f"Voice message ({_format_duration_label(latest_msg.audio_duration_sec)})"
        else:
            preview = latest_msg.text

    return schemas.ConversationResponse(
        id=conv.id,
        customer_id=conv.customer_id,
        worker_user_id=conv.worker_user_id,
        booking_id=conv.booking_id,
        other_user_id=other_id,
        other_user_name=other_user.name if other_user else f"User #{other_id}",
        other_user_role=other_user.role if other_user else "",
        last_message_preview=preview,
        last_message_type=last_type,
        last_message_at=conv.last_message_at,
        unread_count=unread_count,
        created_at=conv.created_at,
    )


@router.post("/conversations", response_model=schemas.ConversationResponse)
def get_or_create_conversation(
    payload: schemas.ConversationCreateRequest,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    if payload.other_user_id == current_user.id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Cannot start a conversation with yourself.",
        )

    other_user = (
        db.query(models.User).filter(models.User.id == payload.other_user_id).first()
    )
    if other_user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Recipient user not found.",
        )

    if current_user.role == "Customer":
        if other_user.role != "Worker":
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Customers can only start conversations with Worker accounts.",
            )
        customer_id = current_user.id
        worker_user_id = other_user.id
    elif current_user.role == "Worker":
        if other_user.role != "Customer":
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Workers can only message Customer accounts.",
            )
        customer_id = other_user.id
        worker_user_id = current_user.id
    else:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Unsupported role for chat.",
        )

    existing = (
        db.query(models.Conversation)
        .options(
            joinedload(models.Conversation.customer),
            joinedload(models.Conversation.worker_user),
        )
        .filter(
            models.Conversation.customer_id == customer_id,
            models.Conversation.worker_user_id == worker_user_id,
        )
        .first()
    )
    if existing is not None:
        if payload.booking_id and existing.booking_id is None:
            existing.booking_id = payload.booking_id
            db.commit()
            db.refresh(existing)
        return _serialize_conversation(db, existing, current_user)

    # Workers cannot initiate a brand-new conversation with a stranger customer.
    linked_booking_id = payload.booking_id
    if current_user.role == "Worker":
        prior_booking = (
            db.query(models.Booking)
            .join(models.WorkerProfile, models.Booking.worker_profile_id == models.WorkerProfile.id)
            .filter(
                models.Booking.customer_id == customer_id,
                models.WorkerProfile.user_id == worker_user_id,
            )
            .order_by(models.Booking.id.desc())
            .first()
        )
        if prior_booking is None:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Workers cannot start a conversation with a customer who has not contacted or booked them.",
            )
        linked_booking_id = linked_booking_id or prior_booking.id

    now = auth_utils.utcnow()
    conv = models.Conversation(
        customer_id=customer_id,
        worker_user_id=worker_user_id,
        booking_id=linked_booking_id,
        created_at=now,
        last_message_at=now,
    )
    db.add(conv)
    db.commit()
    conv = _get_conversation_or_403(db, conv.id, current_user)
    return _serialize_conversation(db, conv, current_user)


@router.get("/conversations", response_model=List[schemas.ConversationResponse])
def list_conversations(
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    rows = (
        db.query(models.Conversation)
        .options(
            joinedload(models.Conversation.customer),
            joinedload(models.Conversation.worker_user),
        )
        .filter(
            (models.Conversation.customer_id == current_user.id)
            | (models.Conversation.worker_user_id == current_user.id)
        )
        .order_by(models.Conversation.last_message_at.desc(), models.Conversation.id.desc())
        .all()
    )
    return [_serialize_conversation(db, c, current_user) for c in rows]


@router.get("/conversations/{conversation_id}/messages", response_model=List[schemas.ChatMessageResponse])
def list_messages(
    conversation_id: int,
    after_id: Optional[int] = Query(default=None, ge=0),
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    _get_conversation_or_403(db, conversation_id, current_user)
    query = db.query(models.Message).filter(
        models.Message.conversation_id == conversation_id
    )
    if after_id is not None:
        query = query.filter(models.Message.id > after_id)
    messages = query.order_by(models.Message.id.asc()).all()
    return [_serialize_message(m) for m in messages]


@router.post(
    "/conversations/{conversation_id}/messages",
    response_model=schemas.ChatMessageResponse,
    status_code=status.HTTP_201_CREATED,
    dependencies=[Depends(rate_limit("chat_text", max_requests=60, window_seconds=60))],
)
def send_text_message(
    conversation_id: int,
    payload: schemas.MessageCreateRequest,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    conv = _get_conversation_or_403(db, conversation_id, current_user)
    now = auth_utils.utcnow()
    msg = models.Message(
        conversation_id=conv.id,
        sender_id=current_user.id,
        type="text",
        text=payload.text,
        created_at=now,
    )
    conv.last_message_at = now
    db.add(msg)
    db.commit()
    db.refresh(msg)
    return _serialize_message(msg)


@router.post(
    "/conversations/{conversation_id}/voice",
    response_model=schemas.ChatMessageResponse,
    status_code=status.HTTP_201_CREATED,
    dependencies=[Depends(rate_limit("chat_voice", max_requests=20, window_seconds=60))],
)
async def send_voice_message(
    conversation_id: int,
    file: UploadFile = File(...),
    duration_sec: int = Form(1),
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    conv = _get_conversation_or_403(db, conversation_id, current_user)

    if duration_sec < 1 or duration_sec > MAX_VOICE_DURATION_SEC:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Voice message duration must be between 1 and 120 seconds.",
        )

    base_mime = (file.content_type or "").split(";")[0].strip().lower()
    ext = _ALLOWED_VOICE_MIME_TO_EXT.get(base_mime)
    if ext is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Unsupported audio format. Allowed: webm, ogg, mp4, mpeg, wav, aac.",
        )

    content = await file.read(MAX_VOICE_BYTES + 1)
    if not content:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Voice message file cannot be empty.",
        )
    if len(content) > MAX_VOICE_BYTES:
        raise HTTPException(
            status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
            detail="Voice message exceeds maximum size of 5 MB.",
        )

    upload_dir = _ensure_voice_dir()
    safe_filename = f"{uuid.uuid4().hex}.{ext}"
    dest_path = (upload_dir / safe_filename).resolve()
    if dest_path.parent != upload_dir.resolve():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid storage path.",
        )
    dest_path.write_bytes(content)

    now = auth_utils.utcnow()
    msg = models.Message(
        conversation_id=conv.id,
        sender_id=current_user.id,
        type="voice",
        text=None,
        audio_path=safe_filename,
        audio_duration_sec=duration_sec,
        created_at=now,
    )
    conv.last_message_at = now
    db.add(msg)
    db.commit()
    db.refresh(msg)
    return _serialize_message(msg)


@router.get("/voice/{message_id}")
def download_voice_message(
    message_id: int,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    msg = (
        db.query(models.Message)
        .options(joinedload(models.Message.conversation))
        .filter(models.Message.id == message_id)
        .first()
    )
    if msg is None or msg.type != "voice" or not msg.audio_path:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Voice message not found.",
        )
    if msg.conversation is None or not _is_participant(msg.conversation, current_user.id):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="You are not allowed to access this voice message.",
        )

    upload_dir = _ensure_voice_dir().resolve()
    audio_file = (upload_dir / msg.audio_path).resolve()
    if audio_file.parent != upload_dir or not audio_file.is_file():
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Voice audio file missing.",
        )

    ext = audio_file.suffix.lstrip(".").lower()
    media_type = _EXT_TO_MIME.get(ext, "application/octet-stream")
    return FileResponse(path=str(audio_file), media_type=media_type)


@router.post("/conversations/{conversation_id}/read")
def mark_conversation_read(
    conversation_id: int,
    db: Session = Depends(get_db),
    current_user: models.User = Depends(get_current_user),
):
    _get_conversation_or_403(db, conversation_id, current_user)
    now = auth_utils.utcnow()
    updated = (
        db.query(models.Message)
        .filter(
            models.Message.conversation_id == conversation_id,
            models.Message.sender_id != current_user.id,
            models.Message.read_at.is_(None),
        )
        .update({"read_at": now}, synchronize_session=False)
    )
    db.commit()
    return {"marked_read": updated}
