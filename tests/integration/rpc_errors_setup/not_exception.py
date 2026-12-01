from kontiki.messaging import rpc


class RpcErrorsNotExceptionService:
    name = "RpcErrorsNotExceptionService"

    @rpc(errors=[object])
    async def get_item(self):
        return None
