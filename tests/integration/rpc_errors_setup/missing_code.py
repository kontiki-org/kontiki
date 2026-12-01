from kontiki.messaging import rpc


class NoCodeError(Exception):
    pass


class RpcErrorsMissingCodeService:
    name = "RpcErrorsMissingCodeService"

    @rpc(errors=[NoCodeError])
    async def get_item(self):
        return None
