import hashlib
import hmac
import uuid
from typing import Any, Dict, List, Optional

import httpx
from fastapi import HTTPException, status

from .config import settings


class RazorpayApiError(Exception):
    def __init__(self, message: str, status_code: int = 502):
        super().__init__(message)
        self.message = message
        self.status_code = status_code


def is_placeholder_razorpay_credentials(
    *,
    key_id: Optional[str] = None,
    key_secret: Optional[str] = None,
) -> bool:
    kid = (key_id if key_id is not None else settings.razorpay_key_id).strip()
    sec = (key_secret if key_secret is not None else settings.razorpay_key_secret).strip()
    if not kid or not sec:
        return True
    lower_id = kid.lower()
    lower_sec = sec.lower()
    return (
        lower_id.startswith("rzp_test_replace")
        or "xxxxxxxx" in lower_id
        or lower_sec.startswith("replace-with")
        or "xxxxxxxx" in lower_sec
    )


def verify_checkout_signature(
    *,
    order_id: str,
    payment_id: str,
    signature: str,
    key_secret: Optional[str] = None,
) -> bool:
    if (
        key_secret is None
        and settings.is_development
        and order_id.startswith("order_dev_")
        and is_placeholder_razorpay_credentials()
        and signature.strip() == f"sig_dev_{order_id}"
    ):
        return True
    secret = (key_secret if key_secret is not None else settings.razorpay_key_secret).strip()
    if not secret:
        return False
    payload = f"{order_id}|{payment_id}".encode("utf-8")
    expected = hmac.new(secret.encode("utf-8"), payload, hashlib.sha256).hexdigest()
    return hmac.compare_digest(expected, signature.strip())


def verify_webhook_signature(
    *,
    raw_body: bytes,
    signature: str,
    webhook_secret: Optional[str] = None,
) -> bool:
    secret = (webhook_secret if webhook_secret is not None else settings.razorpay_webhook_secret).strip()
    if not secret or not signature:
        return False
    expected = hmac.new(secret.encode("utf-8"), raw_body, hashlib.sha256).hexdigest()
    return hmac.compare_digest(expected, signature.strip())


class RazorpayRouteClient:
    """Thin Razorpay Route & Checkout REST client backed by httpx."""

    base_url = "https://api.razorpay.com"

    def __init__(
        self,
        *,
        key_id: Optional[str] = None,
        key_secret: Optional[str] = None,
        http_client: Optional[httpx.Client] = None,
    ):
        self.key_id = (key_id if key_id is not None else settings.razorpay_key_id).strip()
        self.key_secret = (key_secret if key_secret is not None else settings.razorpay_key_secret).strip()
        self._http_client = http_client

    @property
    def _use_dev_simulation(self) -> bool:
        return (
            self._http_client is None
            and settings.is_development
            and is_placeholder_razorpay_credentials(
                key_id=self.key_id,
                key_secret=self.key_secret,
            )
        )

    def _require_credentials(self) -> tuple[str, str]:
        if is_placeholder_razorpay_credentials(
            key_id=self.key_id,
            key_secret=self.key_secret,
        ):
            raise RazorpayApiError(
                "Razorpay TEST credentials (RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET) are not configured on the backend.",
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            )
        return self.key_id, self.key_secret

    def _request(
        self,
        method: str,
        path: str,
        *,
        json_body: Optional[Dict[str, Any]] = None,
    ) -> Dict[str, Any]:
        key_id, key_secret = self._require_credentials()
        url = f"{self.base_url}{path}"
        try:
            if self._http_client is not None:
                resp = self._http_client.request(
                    method,
                    url,
                    json=json_body,
                    auth=(key_id, key_secret),
                    timeout=15.0,
                )
            else:
                with httpx.Client(timeout=15.0) as client:
                    resp = client.request(
                        method,
                        url,
                        json=json_body,
                        auth=(key_id, key_secret),
                    )
        except httpx.HTTPError as exc:
            raise RazorpayApiError(f"Razorpay network error: {exc}") from exc

        if resp.status_code >= 400:
            detail = "Razorpay API error"
            try:
                err_data = resp.json()
                detail = (
                    (err_data.get("error") or {}).get("description")
                    or err_data.get("message")
                    or detail
                )
            except Exception:
                pass
            raise RazorpayApiError(detail, status_code=status.HTTP_502_BAD_GATEWAY)

        return resp.json()

    def create_linked_account(
        self,
        *,
        reference_id: str,
        email: str,
        phone: str,
        legal_business_name: str,
        business_type: str,
        contact_name: str,
    ) -> Dict[str, Any]:
        if self._use_dev_simulation:
            return {
                "id": f"acc_dev_{uuid.uuid4().hex[:14]}",
                "status": "activated",
                "email": email,
                "reference_id": reference_id,
            }
        return self._request(
            "POST",
            "/v2/accounts",
            json_body={
                "email": email,
                "phone": phone,
                "type": "route",
                "reference_id": reference_id,
                "legal_business_name": legal_business_name,
                "business_type": business_type,
                "contact_name": contact_name,
                "profile": {
                    "category": "utilities",
                    "subcategory": "repair_and_maintenance",
                },
            },
        )

    def create_stakeholder(
        self,
        *,
        account_id: str,
        name: str,
        email: str,
        phone: str,
        pan: str,
    ) -> Dict[str, Any]:
        if self._use_dev_simulation:
            return {
                "id": f"sth_dev_{uuid.uuid4().hex[:14]}",
                "name": name,
                "email": email,
            }
        return self._request(
            "POST",
            f"/v2/accounts/{account_id}/stakeholders",
            json_body={
                "name": name,
                "email": email,
                "phone": {"primary": phone},
                "kyc": {"pan": pan},
                "relationship": {"director": True, "executive": True},
            },
        )

    def request_and_configure_route_product(
        self,
        *,
        account_id: str,
        beneficiary_name: str,
        bank_account_number: Optional[str] = None,
        ifsc_code: Optional[str] = None,
        upi_id: Optional[str] = None,
    ) -> Dict[str, Any]:
        if self._use_dev_simulation:
            return {
                "id": f"prd_dev_{uuid.uuid4().hex[:14]}",
                "product_name": "route",
                "activation_status": "activated",
            }
        product = self._request(
            "POST",
            f"/v2/accounts/{account_id}/products",
            json_body={"product_name": "route", "tnc_accepted": True},
        )
        product_id = product["id"]

        settlements: Dict[str, Any]
        if bank_account_number and ifsc_code:
            settlements = {
                "account_number": bank_account_number,
                "ifsc_code": ifsc_code,
                "beneficiary_name": beneficiary_name,
            }
        else:
            settlements = {
                "vpa": upi_id,
                "beneficiary_name": beneficiary_name,
            }

        configured = self._request(
            "PATCH",
            f"/v2/accounts/{account_id}/products/{product_id}",
            json_body={
                "settlements": settlements,
                "tnc_accepted": True,
            },
        )
        return configured

    def create_order_with_transfer(
        self,
        *,
        amount_paise: int,
        receipt: str,
        worker_account_id: str,
        worker_amount_paise: int,
        booking_id: int,
    ) -> Dict[str, Any]:
        transfers: List[Dict[str, Any]] = [
            {
                "account": worker_account_id,
                "amount": worker_amount_paise,
                "currency": "INR",
                "on_hold": True,
                "notes": {"job_id": str(booking_id)},
            }
        ]
        if self._use_dev_simulation:
            return {
                "id": f"order_dev_{uuid.uuid4().hex[:14]}",
                "amount": amount_paise,
                "currency": "INR",
                "receipt": receipt,
                "notes": {"job_id": str(booking_id)},
                "transfers": [
                    {
                        "id": f"trf_dev_{uuid.uuid4().hex[:14]}",
                        "account": worker_account_id,
                        "amount": worker_amount_paise,
                        "currency": "INR",
                        "on_hold": True,
                    }
                ],
            }
        return self._request(
            "POST",
            "/v1/orders",
            json_body={
                "amount": amount_paise,
                "currency": "INR",
                "receipt": receipt,
                "notes": {"job_id": str(booking_id)},
                "transfers": transfers,
            },
        )

    def fetch_payment_transfers(self, payment_id: str) -> List[Dict[str, Any]]:
        if self._use_dev_simulation:
            return [{"id": f"trf_dev_{uuid.uuid4().hex[:14]}", "on_hold": True}]
        data = self._request("GET", f"/v1/payments/{payment_id}/transfers")
        items = data.get("items") or []
        return [item for item in items if isinstance(item, dict)]

    def release_transfer(self, transfer_id: str) -> Dict[str, Any]:
        if self._use_dev_simulation:
            return {"id": transfer_id, "on_hold": False}
        return self._request(
            "PATCH",
            f"/v1/transfers/{transfer_id}",
            json_body={"on_hold": False},
        )

    def refund_payment(
        self,
        *,
        payment_id: str,
        amount_paise: int,
        notes: Optional[Dict[str, str]] = None,
    ) -> Dict[str, Any]:
        if self._use_dev_simulation:
            return {
                "id": f"rfnd_dev_{uuid.uuid4().hex[:14]}",
                "payment_id": payment_id,
                "amount": amount_paise,
            }
        return self._request(
            "POST",
            f"/v1/payments/{payment_id}/refund",
            json_body={
                "amount": amount_paise,
                "reverse_all": 1,
                "notes": notes or {},
            },
        )


def get_razorpay_client() -> RazorpayRouteClient:
    return RazorpayRouteClient()


def map_razorpay_error_to_http(exc: RazorpayApiError) -> HTTPException:
    return HTTPException(status_code=exc.status_code, detail=exc.message)
