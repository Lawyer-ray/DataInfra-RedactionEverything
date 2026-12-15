"""投标模式全局配置 API（乙方律所名称等）。"""
from fastapi import APIRouter, Depends

from app.core.auth import require_auth
from app.services import bid_mode
from app.services.bid_mode import BidConfig, BidConfigUpdateRequest

router = APIRouter()


@router.get("/bid-config", response_model=BidConfig)
async def get_bid_config(owner_id: str = Depends(require_auth)):
    """读取当前用户的投标模式全局配置。"""
    return bid_mode.get_bid_config(owner_id=owner_id)


@router.put("/bid-config", response_model=BidConfig)
async def update_bid_config(
    request: BidConfigUpdateRequest,
    owner_id: str = Depends(require_auth),
):
    """保存投标模式全局配置（乙方律所名称列表）。"""
    return bid_mode.update_bid_config(request.law_firm_names, owner_id=owner_id)
