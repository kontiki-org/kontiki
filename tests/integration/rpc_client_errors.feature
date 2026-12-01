Feature: RPC client errors

    An @rpc handler may declare client errors with errors=[...]. A raise
    of a listed type becomes a client error. rpc_error stays valid and is
    gated when a list is declared. Omitted errors= keeps today's behaviour.

    The caller receives RpcClientError or RpcServerError (code + message).

    TestService entrypoints:

    - rpc_errors_declared(item_id: str) — errors=[ItemNotFound]
      ItemNotFound.code = "NOT_FOUND"
    - rpc_errors_empty(item_id: str) — errors=[]
    - rpc_errors_omitted — no errors=
    - rpc_errors_mro — errors=[AppError, ItemNotFound]
      AppError.code = "APP"
      ItemNotFound(AppError).code = "NOT_FOUND"
    - rpc_errors_mro_base — errors=[AppError]
    - rpc_errors_inherited — errors=[MissingItem]
      MissingItem(ItemNotFound) has no own code (inherits "NOT_FOUND")
    - rpc_errors_nested — errors=[ItemNotFound]
    - rpc_errors_yield — errors=[ItemNotFound]

    Rules locked by these scenarios:
    - raise of a listed type → RpcClientError with that class code and str(e).
    - raise of an unlisted type → RpcServerError / INTERNAL_ERROR.
    - omitted errors= → raise stays RpcServerError.
    - errors=[] → no raise maps to RpcClientError.
    - rpc_error with a listed code (or INVALID_ARGUMENT) → RpcClientError.
    - rpc_error with any other code when errors is a list → RpcServerError.
    - TypeAdapter INVALID_ARGUMENT still applies when errors is a list.
    - MRO: closest listed base wins; a listed ancestor maps a subclass.
    - Inherited class code is used when the listed class does not redeclare it.
    - RpcClientError from a nested call is not mapped unless that type is listed.
    - A listed raise before yield is RpcClientError; after yield it does not
      change the reply already sent.

    Background:
        Given the test service is running

    # ------------------------------------------------------------
    # Listed raise
    # ------------------------------------------------------------
    @single_instance
    Scenario: A listed raise is a client error
        When the rpc_errors_declared method raises ItemNotFound
            """
            No item missing
            """
        Then the call raises RpcClientError
            """
            {
                "code": "NOT_FOUND",
                "message": "No item missing"
            }
            """

    @single_instance
    Scenario: A successful call is unchanged when errors are declared
        When I call the rpc_errors_declared method with the following parameters
            """
            {
                "item_id": "ok"
            }
            """
        Then the test service should return the result
            """
            ok
            """

    @single_instance
    Scenario: An unlisted raise on a declared RPC is a server error
        When the rpc_errors_declared method raises RuntimeError
            """
            unexpected
            """
        Then the call raises RpcServerError
            """
            {
                "code": "INTERNAL_ERROR",
                "message": "unexpected"
            }
            """

    # ------------------------------------------------------------
    # Omitted / empty
    # ------------------------------------------------------------
    @single_instance
    Scenario: A raise without errors= stays a server error
        When the rpc_errors_omitted method raises ItemNotFound
            """
            No item missing
            """
        Then the call raises RpcServerError
            """
            {
                "code": "INTERNAL_ERROR",
                "message": "No item missing"
            }
            """

    @single_instance
    Scenario: A raise on errors=[] is a server error
        When the rpc_errors_empty method raises ItemNotFound
            """
            No item missing
            """
        Then the call raises RpcServerError
            """
            {
                "code": "INTERNAL_ERROR",
                "message": "No item missing"
            }
            """

    # ------------------------------------------------------------
    # rpc_error gate
    # ------------------------------------------------------------
    @single_instance
    Scenario: rpc_error with a declared code is a client error
        When the rpc_errors_declared method returns rpc_error
            """
            {
                "code": "NOT_FOUND",
                "message": "No item missing"
            }
            """
        Then the call raises RpcClientError
            """
            {
                "code": "NOT_FOUND",
                "message": "No item missing"
            }
            """

    @single_instance
    Scenario: rpc_error INVALID_ARGUMENT is allowed when errors are declared
        When the rpc_errors_declared method returns rpc_error
            """
            {
                "code": "INVALID_ARGUMENT",
                "message": "bad"
            }
            """
        Then the call raises RpcClientError
            """
            {
                "code": "INVALID_ARGUMENT",
                "message": "bad"
            }
            """

    @single_instance
    Scenario: rpc_error with an undeclared code is a server error
        When the rpc_errors_declared method returns rpc_error
            """
            {
                "code": "UNKNOWN",
                "message": "undeclared"
            }
            """
        Then the call raises RpcServerError
            """
            {
                "code": "INTERNAL_ERROR",
                "message": "Undeclared RPC client error code UNKNOWN"
            }
            """

    @single_instance
    Scenario: rpc_error with a business code on errors=[] is a server error
        When the rpc_errors_empty method returns rpc_error
            """
            {
                "code": "UNKNOWN",
                "message": "undeclared"
            }
            """
        Then the call raises RpcServerError
            """
            {
                "code": "INTERNAL_ERROR",
                "message": "Undeclared RPC client error code UNKNOWN"
            }
            """

    # ------------------------------------------------------------
    # TypeAdapter
    # ------------------------------------------------------------
    @single_instance
    Scenario: Invalid typed argument is INVALID_ARGUMENT when errors are declared
        When I call the rpc_errors_declared method with the following parameters
            """
            {
                "item_id": {"not": "a string"}
            }
            """
        Then the call raises RpcClientError
            """
            {
                "code": "INVALID_ARGUMENT",
                "message": "Invalid argument"
            }
            """

    @single_instance
    Scenario: Invalid typed argument is INVALID_ARGUMENT when errors=[]
        When I call the rpc_errors_empty method with the following parameters
            """
            {
                "item_id": {"not": "a string"}
            }
            """
        Then the call raises RpcClientError
            """
            {
                "code": "INVALID_ARGUMENT",
                "message": "Invalid argument"
            }
            """

    # ------------------------------------------------------------
    # MRO / inherited code
    # ------------------------------------------------------------
    @single_instance
    Scenario: The closest listed class supplies the client error code
        When the rpc_errors_mro method raises ItemNotFound
            """
            gone
            """
        Then the call raises RpcClientError
            """
            {
                "code": "NOT_FOUND",
                "message": "gone"
            }
            """

    @single_instance
    Scenario: A listed ancestor maps a subclass raise
        When the rpc_errors_mro method raises AppError
            """
            app
            """
        Then the call raises RpcClientError
            """
            {
                "code": "APP",
                "message": "app"
            }
            """

    @single_instance
    Scenario: A listed ancestor maps a subclass that is not itself listed
        When the rpc_errors_mro_base method raises ItemNotFound
            """
            gone
            """
        Then the call raises RpcClientError
            """
            {
                "code": "APP",
                "message": "gone"
            }
            """

    @single_instance
    Scenario: A listed subclass may inherit its code from a base
        When the rpc_errors_inherited method raises MissingItem
            """
            gone
            """
        Then the call raises RpcClientError
            """
            {
                "code": "NOT_FOUND",
                "message": "gone"
            }
            """

    # ------------------------------------------------------------
    # Nested RpcClientError
    # ------------------------------------------------------------
    @single_instance
    Scenario: Re-raising RpcClientError is a server error unless that type is listed
        When the rpc_errors_nested method raises RpcClientError
            """
            peer [NOT_FOUND]: gone
            """
        Then the call raises RpcServerError
            """
            {
                "code": "INTERNAL_ERROR",
                "message": "peer [NOT_FOUND]: gone"
            }
            """

    # ------------------------------------------------------------
    # Yield
    # ------------------------------------------------------------
    @single_instance
    Scenario: A listed raise before yield is a client error
        When the rpc_errors_yield method raises ItemNotFound before the yield
            """
            No item missing
            """
        Then the call raises RpcClientError
            """
            {
                "code": "NOT_FOUND",
                "message": "No item missing"
            }
            """

    @single_instance
    Scenario: A listed raise after yield does not change the reply already sent
        When the rpc_errors_yield method yields "accepted" then raises ItemNotFound
            """
            No item missing
            """
        Then the test service should return the result
            """
            accepted
            """
