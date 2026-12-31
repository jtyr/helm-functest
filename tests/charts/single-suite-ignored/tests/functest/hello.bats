#!/usr/bin/env bats

function setup() {
    bats_load_library helm-functest
}

@test 'creates the ConfigMap' {
    run verify "'.data.message' is 'Hello World!' for configmaps named '^hello$'"
    assert_success
}
