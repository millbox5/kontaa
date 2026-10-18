from __future__ import annotations

from fastapi import APIRouter

from app.backend import validate_licence
from app.models.wire import WpLicenceValidateBody, WpLicenceValidateResponse

router = APIRouter(tags=["licence"])


@router.post("/api/v1/licence/validate", response_model=WpLicenceValidateResponse)
def licence_validate(body: WpLicenceValidateBody) -> WpLicenceValidateResponse:
    return validate_licence(
        licence_key=body.licenceKey,
        school_code=body.schoolCode,
        install_id=body.installId,
        machine_id=body.machineId,
        app_version=body.appVersion,
    )
