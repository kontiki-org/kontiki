"""Call ClientErrorsExampleService and branch on RpcClientError / RpcServerError.

Prerequisites:
  make run-amqp
  make run-rpc-client-errors-service

Then:
  make run-rpc-client-errors-example
"""

import asyncio

from kontiki.messaging import Messenger, RpcClientError, RpcProxy, RpcServerError


class ClientErrorsExampleProxy(RpcProxy):
    def __init__(self, messenger):
        super().__init__(messenger, service_name="ClientErrorsExampleService")


async def main():
    amqp_url = "amqp://guest:guest@localhost"
    async with Messenger(amqp_url=amqp_url, standalone=True) as messenger:
        proxy = ClientErrorsExampleProxy(messenger)

        print("ok → result")
        print(" ", await proxy.get_item(item_id="ok"))

        print("missing → raise ItemNotFound → RpcClientError NOT_FOUND")
        try:
            await proxy.get_item(item_id="missing")
        except RpcClientError as e:
            print(f"  {type(e).__name__} code={e.code} message={e.message}")

        print("via_rpc_error → return rpc_error → RpcClientError NOT_FOUND")
        try:
            await proxy.get_item(item_id="via_rpc_error")
        except RpcClientError as e:
            print(f"  {type(e).__name__} code={e.code} message={e.message}")

        print("boom → unlisted raise → RpcServerError INTERNAL_ERROR")
        try:
            await proxy.get_item(item_id="boom")
        except RpcServerError as e:
            print(f"  {type(e).__name__} code={e.code} message={e.message}")


if __name__ == "__main__":
    asyncio.run(main())
