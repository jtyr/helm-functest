#!/usr/bin/env bats

function setup() {
    bats_load_library helm-functest
}

@test 'runs one replica' {
    run verify "'.status.readyReplicas' is '1' for deployments named '^hello$'"
    assert_success
}
