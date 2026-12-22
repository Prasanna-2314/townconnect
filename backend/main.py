from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.httpsredirect import HTTPSRedirectMiddleware

from .config import settings
from .database import init_db
from .routers import app_version, auth, bookings, chat, dev, payments, requirements, workers

init_db()

app = FastAPI(
    title="VillageConnect API",
    description="Secure Authentication & Local Worker Finder API",
)

if settings.https_only:
    app.add_middleware(HTTPSRedirectMiddleware)

app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.allowed_origins,
    allow_credentials=True,
    allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
    allow_headers=["Authorization", "Content-Type", "X-Razorpay-Signature", "X-Razorpay-Event-Id"],
)

app.include_router(auth.router)
app.include_router(app_version.router)
app.include_router(workers.router)
app.include_router(bookings.router)
app.include_router(payments.router)
app.include_router(chat.router)
app.include_router(requirements.router)
if not settings.is_production:
    app.include_router(dev.router)


@app.get("/")
def read_root():
    return {"message": "Welcome to the VillageConnect API"}
