from kontiki.messaging import rpc


class ReservedInvalidArgument(Exception):
    code = "INVALID_ARGUMENT"


class RpcErrorsReservedInvalidArgumentService:
    name = "RpcErrorsReservedInvalidArgumentService"

    @rpc(errors=[ReservedInvalidArgument])
    async def get_item(self):
        return None
