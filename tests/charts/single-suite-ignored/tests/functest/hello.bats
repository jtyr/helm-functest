#!/usr/bin/env bats

function setup() {
    bats_load_library functest
}

@test 'creates the ConfigMap' {
    run verify "'.data.message' is 'Hello World!' for configmaps named '^hello$'"
    assert_success
}
