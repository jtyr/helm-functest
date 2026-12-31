#!/usr/bin/env bats

function setup() {
    bats_load_library helm-functest
}

@test 'runs two replicas' {
    run kubectl get deployment hello --output 'jsonpath={.status.readyReplicas}'

    assert_success
    assert_output '2'
}
