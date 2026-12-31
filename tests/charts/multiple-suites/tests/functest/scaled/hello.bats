#!/usr/bin/env bats

function setup() {
    bats_load_library helm-functest
}

@test 'runs two replicas' {
    run verify "there are 2 pods named '^hello-'"
    assert_success

    run verify "'.status.readyReplicas' is '2' for deployments named '^hello$'"
    assert_success
}
