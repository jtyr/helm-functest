#!/usr/bin/env bats

function setup() {
    bats_load_library functest
}

@test 'returns the message' {
    # The endpoints can be created a moment after the Pod is ready
    run retry 30 service_get hello:http

    assert_success
    assert_output 'Hello World!'
}
