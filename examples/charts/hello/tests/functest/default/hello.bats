#!/usr/bin/env bats

function setup() {
    bats_load_library helm-functest
}

@test 'returns the message' {
    run service_get hello:http

    assert_success
    assert_output 'Hello World!'
}
