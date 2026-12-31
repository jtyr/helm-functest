#!/usr/bin/env bats

function setup() {
    bats_load_library helm-functest
}

@test 'fails because nothing is installed' {
    run service_get hello:http

    assert_success
}
