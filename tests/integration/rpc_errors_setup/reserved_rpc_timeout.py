from kontiki.messaging import rpc


class ReservedRpcTimeout(Exception):
    code = "RPC_TIMEOUT"


class RpcErrorsReservedRpcTimeoutService:
    name = "RpcErrorsReservedRpcTimeoutService"

    @rpc(errors=[ReservedRpcTimeout])
    async def get_item(self):
        return None
