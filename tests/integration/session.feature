@session
Feature: Bidirectional event session

    open_session pairs the caller instance with the peer instance that
    accepts the handshake. The caller publishes on that session.
    session-peer handles work.step in session, calls get_session, and
    publishes work.reply to the sender with the same payload. The reply
    reaches the caller instance that sent the event. Another replica of
    either service does not receive the session events.

    get_session fails when the current handler is not a session event.

    Background:
        Given two instances of session-caller and two instances of session-peer are running

    Scenario: the peer replies to the instance that opened the session
        When session-caller opens a session to session-peer and publishes the work.step event with the following payload
            """
            {
                "ref": "run-1",
                "n": 1
            }
            """
        Then the session-peer instance in the session receives the session event work.step with the following payload
            """
            {
                "ref": "run-1",
                "n": 1
            }
            """
        Then the session-peer instance outside the session receives no session event work.step
        Then the session-caller instance that opened the session receives the session event work.reply with the following payload
            """
            {
                "ref": "run-1",
                "n": 1
            }
            """
        Then the other session-caller instance receives no session event work.reply

    Scenario: a later publish stays on the same pair of instances
        When session-caller opens a session to session-peer and publishes the work.step event with the following payload
            """
            {
                "ref": "run-1",
                "n": 1
            }
            """
        Then the session-peer instance in the session receives the session event work.step with the following payload
            """
            {
                "ref": "run-1",
                "n": 1
            }
            """
        Then the session-peer instance outside the session receives no session event work.step
        Then the session-caller instance that opened the session receives the session event work.reply with the following payload
            """
            {
                "ref": "run-1",
                "n": 1
            }
            """
        Then the other session-caller instance receives no session event work.reply
        When session-caller publishes the work.step event on the same session with the following payload
            """
            {
                "ref": "run-1",
                "n": 2
            }
            """
        Then the session-peer instance in the session receives the session event work.step with the following payload
            """
            {
                "ref": "run-1",
                "n": 2
            }
            """
        Then the session-peer instance outside the session receives no session event work.step
        Then the session-caller instance that opened the session receives the session event work.reply with the following payload
            """
            {
                "ref": "run-1",
                "n": 2
            }
            """
        Then the other session-caller instance receives no session event work.reply

    Scenario: get_session fails outside a session event
        When session-caller gets the current session outside a session event
        Then session-caller should return the error
            """
            {
                "code": "INTERNAL_ERROR",
                "message": "get_session() requires the current handler to be a session event"
            }
            """
