#!/usr/bin/env bats

function setup() {
    bats_load_library helm-functest
}

@test 'runs the container' {
    run verify "'.status.readyReplicas' is '1' for deployments named '^hello$'"
    assert_success
}
