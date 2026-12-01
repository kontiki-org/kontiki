import logging

from kontiki.delegate import ServiceDelegate
from kontiki.messaging import rpc, rpc_error


class ItemNotFound(Exception):
    code = "NOT_FOUND"


class ClientErrorsExampleDelegate(ServiceDelegate):
    async def get_item(self, item_id):
        logging.info("get_item item_id=%s", item_id)
        if item_id == "missing":
            raise ItemNotFound(f"No item {item_id}")
        if item_id == "via_rpc_error":
            return rpc_error("NOT_FOUND", f"No item {item_id}")
        if item_id == "boom":
            raise RuntimeError("unexpected failure")
        return {"id": item_id}


class ClientErrorsExampleService:
    """RPC client errors declared with @rpc(errors=[…])."""

    name = "ClientErrorsExampleService"
    delegate = ClientErrorsExampleDelegate()

    @rpc(errors=[ItemNotFound])
    async def get_item(self, item_id: str):
        """Fetch an item; ItemNotFound is a declared client error."""
        return await self.delegate.get_item(item_id)
