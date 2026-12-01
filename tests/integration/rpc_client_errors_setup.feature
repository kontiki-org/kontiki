@rpc_client_errors_setup
Feature: RPC client errors — setup

    When errors= is a list, Kontiki checks the listed classes at startup.
    An invalid declaration refuses to arm the entrypoint: the process does
    not stay up. There is no silent fallback.

    Each scenario starts one service whose only defect is the errors=
    declaration (YAML is the usual kontiki bootstrap):

    - RpcErrorsNotExceptionService — get_item lists a non-Exception class
    - RpcErrorsMissingCodeService — get_item lists an Exception with no code
    - RpcErrorsDuplicateCodeService — get_item lists ItemNotFound and
      AliasNotFound, both resolving to code "NOT_FOUND"
    - RpcErrorsReservedInvalidArgumentService — listed code INVALID_ARGUMENT
    - RpcErrorsReservedInternalErrorService — listed code INTERNAL_ERROR
    - RpcErrorsReservedRpcTimeoutService — listed code RPC_TIMEOUT

    Rules locked by these scenarios:
    - A listed entry must be an Exception class.
    - A listed class must expose a non-empty string code (including inherited).
    - Resolved codes in the list must be unique.
    - INVALID_ARGUMENT, INTERNAL_ERROR, and RPC_TIMEOUT are forbidden as
      declared business codes.

    Scenario: the process does not start when a listed error is not an Exception
        When I start the RpcErrorsNotExceptionService with the following configuration
            """
            kontiki:
              amqp:
                url: amqp://guest:guest@localhost/

            logging:
              version: 1
              disable_existing_loggers: True
              handlers:
                console:
                  class: logging.StreamHandler
                  level: DEBUG
              root:
                handlers: [console]
                level: DEBUG
            """
        Then the service is not running

    Scenario: the process does not start when a listed error has no code
        When I start the RpcErrorsMissingCodeService with the following configuration
            """
            kontiki:
              amqp:
                url: amqp://guest:guest@localhost/

            logging:
              version: 1
              disable_existing_loggers: True
              handlers:
                console:
                  class: logging.StreamHandler
                  level: DEBUG
              root:
                handlers: [console]
                level: DEBUG
            """
        Then the service is not running

    Scenario: the process does not start when two listed errors share a code
        When I start the RpcErrorsDuplicateCodeService with the following configuration
            """
            kontiki:
              amqp:
                url: amqp://guest:guest@localhost/

            logging:
              version: 1
              disable_existing_loggers: True
              handlers:
                console:
                  class: logging.StreamHandler
                  level: DEBUG
              root:
                handlers: [console]
                level: DEBUG
            """
        Then the service is not running

    Scenario Outline: the process does not start when a listed error code is reserved
        When I start the <service> with the following configuration
            """
            kontiki:
              amqp:
                url: amqp://guest:guest@localhost/

            logging:
              version: 1
              disable_existing_loggers: True
              handlers:
                console:
                  class: logging.StreamHandler
                  level: DEBUG
              root:
                handlers: [console]
                level: DEBUG
            """
        Then the service is not running

        Examples:
            | service                                    |
            | RpcErrorsReservedInvalidArgumentService    |
            | RpcErrorsReservedInternalErrorService      |
            | RpcErrorsReservedRpcTimeoutService         |
