@registry
Feature: Service registry

    Services register with a logical registration group
    (kontiki.registration.group). When the key is absent, blank,
    or whitespace-only, the group is business. Any other non-empty
    string after strip is accepted (no allow-list in V1).
    The group is a first-class register field and appears in
    get_services metadata and on registry.instance.registered.
    Each registration includes service_version (application)
    and kontiki_version (framework version at register()).
    Both appear in get_services metadata and on
    registry.instance.registered.
    Each registration also lists the entrypoints armed on that
    instance. RegistryTestService announces its RPC methods, then
    the HTTP routes it serves. The internal session RPC and the
    automatic OpenAPI routes are absent.

    Each instance in get_services carries status, last_heartbeat
    (ISO-8601 UTC of the last heartbeat received by the registry,
    or null if none), degraded_reason (last non-empty reason while
    degraded, otherwise null), and registration metadata.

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

    Scenario: a registered service appears as active
        When I call the get_services method with the following parameters
            """
            {}
            """
        Then the registry service should return the result
            """
            {
                "RegistryTestService": {
                    "[REGISTRY_TEST_INSTANCE_ID]": {
                        "status": "active",
                        "last_heartbeat": "[TIMESTAMP]",
                        "degraded_reason": null,
                        "metadata": {
                            "service_name": "RegistryTestService",
                            "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                            "host": "[REGISTRY_TEST_HOST]",
                            "pid": "[REGISTRY_TEST_PID]",
                            "service_version": "1.0.0",
                            "kontiki_version": "[KONTIKI_VERSION]",
                            "heartbeat_interval": 2,
                            "group": "business",
                            "entrypoints": [
                                {
                                    "type": "rpc",
                                    "name": "add_test_context",
                                    "handler": "add_test_context"
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_mapped_rpc_error",
                                    "handler": "raise_mapped_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_uncaught_exception",
                                    "handler": "raise_uncaught_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "report_test_exception",
                                    "handler": "report_test_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_rpc_error",
                                    "handler": "return_rpc_error"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_undeclared_rpc_error",
                                    "handler": "return_undeclared_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "set_degraded",
                                    "handler": "set_degraded"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_http_error",
                                    "handler": "raise_http_error"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_mapped",
                                    "handler": "raise_mapped_http"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_uncaught",
                                    "handler": "raise_uncaught_http"
                                }
                            ]
                        }
                    }
                }
            }
            """

    Scenario: degraded heartbeat is reflected as degraded status
        When I call the set_degraded method with the following parameters
            """
            {
                "degraded": true
            }
            """
        And I wait for the next registry heartbeat
        When I call the get_services method with the following parameters
            """
            {}
            """
        Then the registry service should return the result
            """
            {
                "RegistryTestService": {
                    "[REGISTRY_TEST_INSTANCE_ID]": {
                        "status": "degraded",
                        "last_heartbeat": "[TIMESTAMP]",
                        "degraded_reason": null,
                        "metadata": {
                            "service_name": "RegistryTestService",
                            "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                            "host": "[REGISTRY_TEST_HOST]",
                            "pid": "[REGISTRY_TEST_PID]",
                            "service_version": "1.0.0",
                            "kontiki_version": "[KONTIKI_VERSION]",
                            "heartbeat_interval": 2,
                            "group": "business",
                            "entrypoints": [
                                {
                                    "type": "rpc",
                                    "name": "add_test_context",
                                    "handler": "add_test_context"
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_mapped_rpc_error",
                                    "handler": "raise_mapped_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_uncaught_exception",
                                    "handler": "raise_uncaught_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "report_test_exception",
                                    "handler": "report_test_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_rpc_error",
                                    "handler": "return_rpc_error"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_undeclared_rpc_error",
                                    "handler": "return_undeclared_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "set_degraded",
                                    "handler": "set_degraded"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_http_error",
                                    "handler": "raise_http_error"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_mapped",
                                    "handler": "raise_mapped_http"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_uncaught",
                                    "handler": "raise_uncaught_http"
                                }
                            ]
                        }
                    }
                }
            }
            """

    Scenario: degraded heartbeat with reason is exposed on get_services
        When I call the set_degraded method with the following parameters
            """
            {
                "degraded": true,
                "reason": "dependency unreachable"
            }
            """
        And I wait for the next registry heartbeat
        When I call the get_services method with the following parameters
            """
            {}
            """
        Then the registry service should return the result
            """
            {
                "RegistryTestService": {
                    "[REGISTRY_TEST_INSTANCE_ID]": {
                        "status": "degraded",
                        "last_heartbeat": "[TIMESTAMP]",
                        "degraded_reason": "dependency unreachable",
                        "metadata": {
                            "service_name": "RegistryTestService",
                            "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                            "host": "[REGISTRY_TEST_HOST]",
                            "pid": "[REGISTRY_TEST_PID]",
                            "service_version": "1.0.0",
                            "kontiki_version": "[KONTIKI_VERSION]",
                            "heartbeat_interval": 2,
                            "group": "business",
                            "entrypoints": [
                                {
                                    "type": "rpc",
                                    "name": "add_test_context",
                                    "handler": "add_test_context"
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_mapped_rpc_error",
                                    "handler": "raise_mapped_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_uncaught_exception",
                                    "handler": "raise_uncaught_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "report_test_exception",
                                    "handler": "report_test_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_rpc_error",
                                    "handler": "return_rpc_error"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_undeclared_rpc_error",
                                    "handler": "return_undeclared_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "set_degraded",
                                    "handler": "set_degraded"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_http_error",
                                    "handler": "raise_http_error"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_mapped",
                                    "handler": "raise_mapped_http"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_uncaught",
                                    "handler": "raise_uncaught_http"
                                }
                            ]
                        }
                    }
                }
            }
            """

    Scenario: recovering from degraded clears degraded_reason
        When I call the set_degraded method with the following parameters
            """
            {
                "degraded": true,
                "reason": "dependency unreachable"
            }
            """
        And I wait for the next registry heartbeat
        When I call the set_degraded method with the following parameters
            """
            {
                "degraded": false
            }
            """
        And I wait for the next registry heartbeat
        When I call the get_services method with the following parameters
            """
            {}
            """
        Then the registry service should return the result
            """
            {
                "RegistryTestService": {
                    "[REGISTRY_TEST_INSTANCE_ID]": {
                        "status": "active",
                        "last_heartbeat": "[TIMESTAMP]",
                        "degraded_reason": null,
                        "metadata": {
                            "service_name": "RegistryTestService",
                            "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                            "host": "[REGISTRY_TEST_HOST]",
                            "pid": "[REGISTRY_TEST_PID]",
                            "service_version": "1.0.0",
                            "kontiki_version": "[KONTIKI_VERSION]",
                            "heartbeat_interval": 2,
                            "group": "business",
                            "entrypoints": [
                                {
                                    "type": "rpc",
                                    "name": "add_test_context",
                                    "handler": "add_test_context"
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_mapped_rpc_error",
                                    "handler": "raise_mapped_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_uncaught_exception",
                                    "handler": "raise_uncaught_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "report_test_exception",
                                    "handler": "report_test_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_rpc_error",
                                    "handler": "return_rpc_error"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_undeclared_rpc_error",
                                    "handler": "return_undeclared_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "set_degraded",
                                    "handler": "set_degraded"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_http_error",
                                    "handler": "raise_http_error"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_mapped",
                                    "handler": "raise_mapped_http"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_uncaught",
                                    "handler": "raise_uncaught_http"
                                }
                            ]
                        }
                    }
                }
            }
            """

    Scenario: reported exception is stored in get_exceptions
        When I call the report_test_exception method with the following parameters
            """
            {}
            """
        When I call the get_filtered_exceptions method with the following parameters
            """
            {
                "filter_field": "instance_id",
                "value": "[REGISTRY_TEST_INSTANCE_ID]"
            }
            """
        Then the registry service should return the result
            """
            [
                {
                    "service_name": "RegistryTestService",
                    "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                    "exception_type": "Exception",
                    "message": "test exception",
                    "timestamp": "[REGISTRY_TEST_EXCEPTION_TIMESTAMP]",
                    "flow_id": "[FLOW_ID]",
                    "hop_id": "[HOP_ID]",
                    "exception_id": "[EXCEPTION_ID]",
                    "entrypoint": "rpc",
                    "operation": "report_test_exception"
                }
            ]
            """

    Scenario: registering a service publishes registry.instance.registered
        Then the registry should publish the registry.instance.registered event with the following payload
            """
            {
                "service_name": "RegistryTestService",
                "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                "host": "[REGISTRY_TEST_HOST]",
                "pid": "[REGISTRY_TEST_PID]",
                "service_version": "1.0.0",
                "kontiki_version": "[KONTIKI_VERSION]",
                "heartbeat_interval": 2,
                "group": "business",
                "entrypoints": [
                    {
                        "type": "rpc",
                        "name": "add_test_context",
                        "handler": "add_test_context"
                    },
                    {
                        "type": "rpc",
                        "name": "raise_mapped_rpc_error",
                        "handler": "raise_mapped_rpc_error",
                        "errors": [
                            "NOT_FOUND"
                        ]
                    },
                    {
                        "type": "rpc",
                        "name": "raise_uncaught_exception",
                        "handler": "raise_uncaught_exception"
                    },
                    {
                        "type": "rpc",
                        "name": "report_test_exception",
                        "handler": "report_test_exception"
                    },
                    {
                        "type": "rpc",
                        "name": "return_rpc_error",
                        "handler": "return_rpc_error"
                    },
                    {
                        "type": "rpc",
                        "name": "return_undeclared_rpc_error",
                        "handler": "return_undeclared_rpc_error",
                        "errors": [
                            "NOT_FOUND"
                        ]
                    },
                    {
                        "type": "rpc",
                        "name": "set_degraded",
                        "handler": "set_degraded"
                    },
                    {
                        "type": "http",
                        "method": "GET",
                        "path": "/raise_http_error",
                        "handler": "raise_http_error"
                    },
                    {
                        "type": "http",
                        "method": "GET",
                        "path": "/raise_mapped",
                        "handler": "raise_mapped_http"
                    },
                    {
                        "type": "http",
                        "method": "GET",
                        "path": "/raise_uncaught",
                        "handler": "raise_uncaught_http"
                    }
                ],
                "timestamp": "[TIMESTAMP]"
            }
            """

    Scenario: a service with registration group platform exposes that group
        Given the registry test service is running with the following configuration
            """
            kontiki:
              amqp:
                url: amqp://guest:guest@localhost/
              registration:
                disable: false
                delay: 0
                group: platform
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
        When I call the get_services method with the following parameters
            """
            {}
            """
        Then the registry service should return the result
            """
            {
                "RegistryTestService": {
                    "[REGISTRY_TEST_INSTANCE_ID]": {
                        "status": "active",
                        "last_heartbeat": "[TIMESTAMP]",
                        "degraded_reason": null,
                        "metadata": {
                            "service_name": "RegistryTestService",
                            "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                            "host": "[REGISTRY_TEST_HOST]",
                            "pid": "[REGISTRY_TEST_PID]",
                            "service_version": "1.0.0",
                            "kontiki_version": "[KONTIKI_VERSION]",
                            "heartbeat_interval": 2,
                            "group": "platform",
                            "entrypoints": [
                                {
                                    "type": "rpc",
                                    "name": "add_test_context",
                                    "handler": "add_test_context"
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_mapped_rpc_error",
                                    "handler": "raise_mapped_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_uncaught_exception",
                                    "handler": "raise_uncaught_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "report_test_exception",
                                    "handler": "report_test_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_rpc_error",
                                    "handler": "return_rpc_error"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_undeclared_rpc_error",
                                    "handler": "return_undeclared_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "set_degraded",
                                    "handler": "set_degraded"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_http_error",
                                    "handler": "raise_http_error"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_mapped",
                                    "handler": "raise_mapped_http"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_uncaught",
                                    "handler": "raise_uncaught_http"
                                }
                            ]
                        }
                    }
                }
            }
            """
        Then the registry should publish the registry.instance.registered event with the following payload
            """
            {
                "service_name": "RegistryTestService",
                "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                "host": "[REGISTRY_TEST_HOST]",
                "pid": "[REGISTRY_TEST_PID]",
                "service_version": "1.0.0",
                "kontiki_version": "[KONTIKI_VERSION]",
                "heartbeat_interval": 2,
                "group": "platform",
                "entrypoints": [
                    {
                        "type": "rpc",
                        "name": "add_test_context",
                        "handler": "add_test_context"
                    },
                    {
                        "type": "rpc",
                        "name": "raise_mapped_rpc_error",
                        "handler": "raise_mapped_rpc_error",
                        "errors": [
                            "NOT_FOUND"
                        ]
                    },
                    {
                        "type": "rpc",
                        "name": "raise_uncaught_exception",
                        "handler": "raise_uncaught_exception"
                    },
                    {
                        "type": "rpc",
                        "name": "report_test_exception",
                        "handler": "report_test_exception"
                    },
                    {
                        "type": "rpc",
                        "name": "return_rpc_error",
                        "handler": "return_rpc_error"
                    },
                    {
                        "type": "rpc",
                        "name": "return_undeclared_rpc_error",
                        "handler": "return_undeclared_rpc_error",
                        "errors": [
                            "NOT_FOUND"
                        ]
                    },
                    {
                        "type": "rpc",
                        "name": "set_degraded",
                        "handler": "set_degraded"
                    },
                    {
                        "type": "http",
                        "method": "GET",
                        "path": "/raise_http_error",
                        "handler": "raise_http_error"
                    },
                    {
                        "type": "http",
                        "method": "GET",
                        "path": "/raise_mapped",
                        "handler": "raise_mapped_http"
                    },
                    {
                        "type": "http",
                        "method": "GET",
                        "path": "/raise_uncaught",
                        "handler": "raise_uncaught_http"
                    }
                ],
                "timestamp": "[TIMESTAMP]"
            }
            """

    Scenario: blank registration group is normalized to business
        Given the registry test service is running with the following configuration
            """
            kontiki:
              amqp:
                url: amqp://guest:guest@localhost/
              registration:
                disable: false
                delay: 0
                group: "   "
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
        When I call the get_services method with the following parameters
            """
            {}
            """
        Then the registry service should return the result
            """
            {
                "RegistryTestService": {
                    "[REGISTRY_TEST_INSTANCE_ID]": {
                        "status": "active",
                        "last_heartbeat": "[TIMESTAMP]",
                        "degraded_reason": null,
                        "metadata": {
                            "service_name": "RegistryTestService",
                            "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                            "host": "[REGISTRY_TEST_HOST]",
                            "pid": "[REGISTRY_TEST_PID]",
                            "service_version": "1.0.0",
                            "kontiki_version": "[KONTIKI_VERSION]",
                            "heartbeat_interval": 2,
                            "group": "business",
                            "entrypoints": [
                                {
                                    "type": "rpc",
                                    "name": "add_test_context",
                                    "handler": "add_test_context"
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_mapped_rpc_error",
                                    "handler": "raise_mapped_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_uncaught_exception",
                                    "handler": "raise_uncaught_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "report_test_exception",
                                    "handler": "report_test_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_rpc_error",
                                    "handler": "return_rpc_error"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_undeclared_rpc_error",
                                    "handler": "return_undeclared_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "set_degraded",
                                    "handler": "set_degraded"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_http_error",
                                    "handler": "raise_http_error"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_mapped",
                                    "handler": "raise_mapped_http"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_uncaught",
                                    "handler": "raise_uncaught_http"
                                }
                            ]
                        }
                    }
                }
            }
            """
        Then the registry should publish the registry.instance.registered event with the following payload
            """
            {
                "service_name": "RegistryTestService",
                "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                "host": "[REGISTRY_TEST_HOST]",
                "pid": "[REGISTRY_TEST_PID]",
                "service_version": "1.0.0",
                "kontiki_version": "[KONTIKI_VERSION]",
                "heartbeat_interval": 2,
                "group": "business",
                "entrypoints": [
                    {
                        "type": "rpc",
                        "name": "add_test_context",
                        "handler": "add_test_context"
                    },
                    {
                        "type": "rpc",
                        "name": "raise_mapped_rpc_error",
                        "handler": "raise_mapped_rpc_error",
                        "errors": [
                            "NOT_FOUND"
                        ]
                    },
                    {
                        "type": "rpc",
                        "name": "raise_uncaught_exception",
                        "handler": "raise_uncaught_exception"
                    },
                    {
                        "type": "rpc",
                        "name": "report_test_exception",
                        "handler": "report_test_exception"
                    },
                    {
                        "type": "rpc",
                        "name": "return_rpc_error",
                        "handler": "return_rpc_error"
                    },
                    {
                        "type": "rpc",
                        "name": "return_undeclared_rpc_error",
                        "handler": "return_undeclared_rpc_error",
                        "errors": [
                            "NOT_FOUND"
                        ]
                    },
                    {
                        "type": "rpc",
                        "name": "set_degraded",
                        "handler": "set_degraded"
                    },
                    {
                        "type": "http",
                        "method": "GET",
                        "path": "/raise_http_error",
                        "handler": "raise_http_error"
                    },
                    {
                        "type": "http",
                        "method": "GET",
                        "path": "/raise_mapped",
                        "handler": "raise_mapped_http"
                    },
                    {
                        "type": "http",
                        "method": "GET",
                        "path": "/raise_uncaught",
                        "handler": "raise_uncaught_http"
                    }
                ],
                "timestamp": "[TIMESTAMP]"
            }
            """

    Scenario: a custom registration group is accepted as-is
        Given the registry test service is running with the following configuration
            """
            kontiki:
              amqp:
                url: amqp://guest:guest@localhost/
              registration:
                disable: false
                delay: 0
                group: ops-mesh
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
        When I call the get_services method with the following parameters
            """
            {}
            """
        Then the registry service should return the result
            """
            {
                "RegistryTestService": {
                    "[REGISTRY_TEST_INSTANCE_ID]": {
                        "status": "active",
                        "last_heartbeat": "[TIMESTAMP]",
                        "degraded_reason": null,
                        "metadata": {
                            "service_name": "RegistryTestService",
                            "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                            "host": "[REGISTRY_TEST_HOST]",
                            "pid": "[REGISTRY_TEST_PID]",
                            "service_version": "1.0.0",
                            "kontiki_version": "[KONTIKI_VERSION]",
                            "heartbeat_interval": 2,
                            "group": "ops-mesh",
                            "entrypoints": [
                                {
                                    "type": "rpc",
                                    "name": "add_test_context",
                                    "handler": "add_test_context"
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_mapped_rpc_error",
                                    "handler": "raise_mapped_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_uncaught_exception",
                                    "handler": "raise_uncaught_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "report_test_exception",
                                    "handler": "report_test_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_rpc_error",
                                    "handler": "return_rpc_error"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_undeclared_rpc_error",
                                    "handler": "return_undeclared_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "set_degraded",
                                    "handler": "set_degraded"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_http_error",
                                    "handler": "raise_http_error"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_mapped",
                                    "handler": "raise_mapped_http"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_uncaught",
                                    "handler": "raise_uncaught_http"
                                }
                            ]
                        }
                    }
                }
            }
            """
        Then the registry should publish the registry.instance.registered event with the following payload
            """
            {
                "service_name": "RegistryTestService",
                "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                "host": "[REGISTRY_TEST_HOST]",
                "pid": "[REGISTRY_TEST_PID]",
                "service_version": "1.0.0",
                "kontiki_version": "[KONTIKI_VERSION]",
                "heartbeat_interval": 2,
                "group": "ops-mesh",
                "entrypoints": [
                    {
                        "type": "rpc",
                        "name": "add_test_context",
                        "handler": "add_test_context"
                    },
                    {
                        "type": "rpc",
                        "name": "raise_mapped_rpc_error",
                        "handler": "raise_mapped_rpc_error",
                        "errors": [
                            "NOT_FOUND"
                        ]
                    },
                    {
                        "type": "rpc",
                        "name": "raise_uncaught_exception",
                        "handler": "raise_uncaught_exception"
                    },
                    {
                        "type": "rpc",
                        "name": "report_test_exception",
                        "handler": "report_test_exception"
                    },
                    {
                        "type": "rpc",
                        "name": "return_rpc_error",
                        "handler": "return_rpc_error"
                    },
                    {
                        "type": "rpc",
                        "name": "return_undeclared_rpc_error",
                        "handler": "return_undeclared_rpc_error",
                        "errors": [
                            "NOT_FOUND"
                        ]
                    },
                    {
                        "type": "rpc",
                        "name": "set_degraded",
                        "handler": "set_degraded"
                    },
                    {
                        "type": "http",
                        "method": "GET",
                        "path": "/raise_http_error",
                        "handler": "raise_http_error"
                    },
                    {
                        "type": "http",
                        "method": "GET",
                        "path": "/raise_mapped",
                        "handler": "raise_mapped_http"
                    },
                    {
                        "type": "http",
                        "method": "GET",
                        "path": "/raise_uncaught",
                        "handler": "raise_uncaught_http"
                    }
                ],
                "timestamp": "[TIMESTAMP]"
            }
            """

    Scenario: unregistering a service publishes registry.instance.deregistered
        When I stop the registry test service
        Then the registry should publish the registry.instance.deregistered event with the following payload
            """
            {
                "service_name": "RegistryTestService",
                "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                "timestamp": "[TIMESTAMP]"
            }
            """

    Scenario: a healthy heartbeat publishes registry.instance.status_changed to active
        And I wait for the next registry heartbeat
        Then the registry should publish the registry.instance.status_changed event with the following payload
            """
            {
                "service_name": "RegistryTestService",
                "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                "previous_status": "down",
                "new_status": "active",
                "timestamp": "[TIMESTAMP]"
            }
            """

    Scenario: a degraded heartbeat publishes registry.instance.status_changed to degraded
        And I wait for the next registry heartbeat
        When I call the set_degraded method with the following parameters
            """
            {
                "degraded": true,
                "reason": "dependency unreachable"
            }
            """
        And I wait for the next registry heartbeat
        Then the registry should publish the registry.instance.status_changed event with the following payload
            """
            {
                "service_name": "RegistryTestService",
                "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                "previous_status": "active",
                "new_status": "degraded",
                "reason": "dependency unreachable",
                "timestamp": "[TIMESTAMP]"
            }
            """

    Scenario: reporting an exception publishes registry.exception.recorded
        When I call the report_test_exception method with the following parameters
            """
            {}
            """
        Then the registry should publish the registry.exception.recorded event with the following payload
            """
            {
                "service_name": "RegistryTestService",
                "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                "exception_type": "Exception",
                "message": "test exception",
                "timestamp": "[TIMESTAMP]",
                "flow_id": "[FLOW_ID]",
                "hop_id": "[HOP_ID]",
                "exception_id": "[EXCEPTION_ID]",
                "entrypoint": "rpc",
                "operation": "report_test_exception"
            }
            """
        When I call the get_filtered_events method with the following parameters
            """
            {
                "filter_field": "event_type",
                "value": "registry.exception.recorded"
            }
            """
        Then the registry service should return the result
            """
            []
            """

    Scenario: added context is stored in the event timeline
        When I call the add_test_context method with the following parameters
            """
            {
                "decision": "queued"
            }
            """
        When I call the get_filtered_events method with the following parameters
            """
            {
                "filter_field": "event_type",
                "value": "registry.context.recorded"
            }
            """
        Then the registry service should return the result
            """
            [
                {
                    "event_type": "registry.context.recorded",
                    "service_name": "RegistryTestService",
                    "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                    "context": {
                        "decision": "queued"
                    },
                    "timestamp": "[TIMESTAMP]",
                    "flow_id": "[FLOW_ID]",
                    "hop_id": "[HOP_ID]",
                    "context_id": "[CONTEXT_ID]",
                    "entrypoint": "rpc",
                    "operation": "add_test_context"
                }
            ]
            """

    Scenario: a missed heartbeat publishes registry.instance.status_changed to down
        And I wait for the next registry heartbeat
        When I kill the registry test service without unregistering
        And I wait for the next registry heartbeat
        And I wait for the next registry heartbeat
        And I wait for the next registry heartbeat
        And I wait for the next registry heartbeat
        Then the registry should publish the registry.instance.status_changed event with the following payload
            """
            {
                "service_name": "RegistryTestService",
                "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                "previous_status": "active",
                "new_status": "down",
                "timestamp": "[TIMESTAMP]"
            }
            """
        When I call the get_services method with the following parameters
            """
            {}
            """
        Then the registry service should return the result
            """
            {
                "RegistryTestService": {
                    "[REGISTRY_TEST_INSTANCE_ID]": {
                        "status": "down",
                        "last_heartbeat": "[TIMESTAMP]",
                        "degraded_reason": null,
                        "metadata": {
                            "service_name": "RegistryTestService",
                            "instance_id": "[REGISTRY_TEST_INSTANCE_ID]",
                            "host": "[REGISTRY_TEST_HOST]",
                            "pid": "[REGISTRY_TEST_PID]",
                            "service_version": "1.0.0",
                            "kontiki_version": "[KONTIKI_VERSION]",
                            "heartbeat_interval": 2,
                            "group": "business",
                            "entrypoints": [
                                {
                                    "type": "rpc",
                                    "name": "add_test_context",
                                    "handler": "add_test_context"
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_mapped_rpc_error",
                                    "handler": "raise_mapped_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "raise_uncaught_exception",
                                    "handler": "raise_uncaught_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "report_test_exception",
                                    "handler": "report_test_exception"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_rpc_error",
                                    "handler": "return_rpc_error"
                                },
                                {
                                    "type": "rpc",
                                    "name": "return_undeclared_rpc_error",
                                    "handler": "return_undeclared_rpc_error",
                                    "errors": [
                                        "NOT_FOUND"
                                    ]
                                },
                                {
                                    "type": "rpc",
                                    "name": "set_degraded",
                                    "handler": "set_degraded"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_http_error",
                                    "handler": "raise_http_error"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_mapped",
                                    "handler": "raise_mapped_http"
                                },
                                {
                                    "type": "http",
                                    "method": "GET",
                                    "path": "/raise_uncaught",
                                    "handler": "raise_uncaught_http"
                                }
                            ]
                        }
                    }
                }
            }
            """
