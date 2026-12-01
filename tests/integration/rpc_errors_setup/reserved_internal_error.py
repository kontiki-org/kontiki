from kontiki.messaging import rpc


class ReservedInternalError(Exception):
    code = "INTERNAL_ERROR"


class RpcErrorsReservedInternalErrorService:
    name = "RpcErrorsReservedInternalErrorService"

    @rpc(errors=[ReservedInternalError])
    async def get_item(self):
        return None
