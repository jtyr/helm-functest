#!/usr/bin/env bats

# Not installed by Helmfile because it would wait for the failing container
function setup_file() {
    helm install hello "$CHART_DIR" --set fail=true
    kubectl wait deployment hello --timeout 60s \
        --for 'jsonpath={.status.unavailableReplicas}=1'
    # Make sure that the container has already failed
    kubectl wait pods --selector app=hello --timeout 120s \
        --for 'jsonpath={.status.containerStatuses[0].lastState.terminated.exitCode}=1'
}

function setup() {
    bats_load_library helm-functest
}

@test 'does not restart the container' {
    run verify "'.status.containerStatuses[0].restartCount' is '0' for pods named '^hello-'"
    assert_success
}
