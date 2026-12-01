@registry
@messaging_contracts_catalog
Feature: RPC client errors — Registry catalog

    Registration RPC entrypoints export an errors field from @rpc(errors=).
    The field is the declared business codes, in declaration order. It does
    not include framework codes. Untyped / undeclared error contracts stay
    as they are: the key is absent when errors= is omitted.

    MessagingContractsCatalogService declares:

    - return_rpc_error — no errors= (field absent)
    - rpc_errors_empty — errors=[]
    - rpc_errors_declared(item_id: str) — errors=[ItemNotFound, Conflict]
      ItemNotFound.code = "NOT_FOUND"
      Conflict.code = "CONFLICT"

    Rules locked by these scenarios:
    - errors omitted → no errors key.
    - errors=[] → "errors": [].
    - otherwise → "errors": codes in declaration order.
    - INVALID_ARGUMENT is not injected, including on typed RPCs.

    Background:
        Given the registry service is running with the following configuration
            """
            kontiki:
              amqp:
                url: amqp://guest:guest@localhost/
              registration:
                disable: true
              http:
                address: 127.0.0.1
                port: 18082

            logging:
              version: 1
              disable_existing_loggers: True
              formatters:
                default:
                  format: "%(asctime)s - %(name)s - %(levelname)s - %(message)s - %(filename)s:%(lineno)d"
              handlers:
                console:
                  class: logging.StreamHandler
                  formatter: default
                  level: DEBUG
              loggers:
                kontiki:
                  handlers: ["console"]
                  level: DEBUG
                  propagate: False
              root:
                handlers: ["console"]
                level: DEBUG
            """

    Scenario: RPC without errors= omits the errors field
        Given the registry test service is running with the following configuration
            """
            kontiki:
              amqp:
                url: amqp://guest:guest@localhost/
              registration:
                disable: false
                delay: 0
              heartbeat:
                interval: 2

            logging:
              version: 1
              disable_existing_loggers: True
              formatters:
                default:
                  format: "%(asctime)s - %(name)s - %(levelname)s - %(message)s - %(filename)s:%(lineno)d"
              handlers:
                console:
                  class: logging.StreamHandler
                  formatter: default
                  level: DEBUG
              loggers:
                kontiki:
                  handlers: ["console"]
                  level: DEBUG
                  propagate: False
              root:
                handlers: ["console"]
                level: DEBUG
            """
        And I wait for the next registry heartbeat
        Then the MessagingContractsCatalogService entrypoint rpc return_rpc_error is
            """
            {
                "type": "rpc",
                "name": "return_rpc_error",
                "handler": "return_rpc_error"
            }
            """

    Scenario: RPC with errors=[] exports an empty errors list
        Given the registry test service is running with the following configuration
            """
            kontiki:
              amqp:
                url: amqp://guest:guest@localhost/
              registration:
                disable: false
                delay: 0
              heartbeat:
                interval: 2

            logging:
              version: 1
              disable_existing_loggers: True
              formatters:
                default:
                  format: "%(asctime)s - %(name)s - %(levelname)s - %(message)s - %(filename)s:%(lineno)d"
              handlers:
                console:
                  class: logging.StreamHandler
                  formatter: default
                  level: DEBUG
              loggers:
                kontiki:
                  handlers: ["console"]
                  level: DEBUG
                  propagate: False
              root:
                handlers: ["console"]
                level: DEBUG
            """
        And I wait for the next registry heartbeat
        Then the MessagingContractsCatalogService entrypoint rpc rpc_errors_empty is
            """
            {
                "type": "rpc",
                "name": "rpc_errors_empty",
                "handler": "rpc_errors_empty",
                "errors": []
            }
            """

    Scenario: Declared RPC errors export codes in declaration order
        Given the registry test service is running with the following configuration
            """
            kontiki:
              amqp:
                url: amqp://guest:guest@localhost/
              registration:
                disable: false
                delay: 0
              heartbeat:
                interval: 2

            logging:
              version: 1
              disable_existing_loggers: True
              formatters:
                default:
                  format: "%(asctime)s - %(name)s - %(levelname)s - %(message)s - %(filename)s:%(lineno)d"
              handlers:
                console:
                  class: logging.StreamHandler
                  formatter: default
                  level: DEBUG
              loggers:
                kontiki:
                  handlers: ["console"]
                  level: DEBUG
                  propagate: False
              root:
                handlers: ["console"]
                level: DEBUG
            """
        And I wait for the next registry heartbeat
        Then the MessagingContractsCatalogService entrypoint rpc rpc_errors_declared is
            """
            {
                "type": "rpc",
                "name": "rpc_errors_declared",
                "handler": "rpc_errors_declared",
                "parameters": [
                    {
                        "name": "item_id",
                        "required": true,
                        "schema": {
                            "type": "string"
                        }
                    }
                ],
                "errors": [
                    "NOT_FOUND",
                    "CONFLICT"
                ]
            }
            """
