from kontiki.messaging import rpc


class ItemNotFound(Exception):
    code = "NOT_FOUND"


class AliasNotFound(Exception):
    code = "NOT_FOUND"


class RpcErrorsDuplicateCodeService:
    name = "RpcErrorsDuplicateCodeService"

    @rpc(errors=[ItemNotFound, AliasNotFound])
    async def get_item(self):
        return None
