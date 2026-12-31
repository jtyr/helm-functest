#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

function setup() {
    SCRIPT="$BATS_TEST_DIRNAME/../scripts/helm-functest.sh"
    PATH="$BATS_TEST_DIRNAME/mocks:$PATH"

    export CALLS="$BATS_TEST_TMPDIR/calls"
    export CHART="$BATS_TEST_TMPDIR/foo"
    export TESTS="$CHART/tests/functest"
    unset GITHUB_ACTIONS K3S_IMAGE K3D_ERROR HELMFILE_ERROR KUBECTL_ERROR

    mkdir --parents "$TESTS"
    touch "$CALLS"
    echo 'name: foo' > "$CHART/Chart.yaml"
}

# Create a suite with a passing test. The `.` creates the only suite.
function create_suite() {
    mkdir --parents "$TESTS/$1"
    touch "$TESTS/$1/k3d.yaml"
    printf '#!/usr/bin/env bats\n\n@test "passes" {\n    true\n}\n' > "$TESTS/$1/foo.bats"
}

@test 'fails without a chart' {
    run "$SCRIPT"
    [[ $status -eq 1 ]]

    run "$SCRIPT" "$BATS_TEST_TMPDIR"
    [[ $status -eq 1 ]]
    [[ $output == *'No Chart.yaml'* ]]
}

@test 'lists all suites' {
    create_suite one
    create_suite two
    mkdir "$TESTS/no-suite"

    run --separate-stderr "$SCRIPT" --list "$CHART"

    [[ $status -eq 0 ]]
    [[ $output == $'one\ntwo' ]]
}

@test 'uses the only suite and warns about the others' {
    create_suite .
    create_suite one

    run --separate-stderr "$SCRIPT" --list "$CHART"

    [[ $status -eq 0 ]]
    [[ $output == '.' ]]
    [[ $stderr == *'WARNING'*'one'* ]]
}

@test 'skips an ignored suite unless it is requested' {
    create_suite one
    create_suite two
    echo 'Takes too long.' > "$TESTS/one/.functestignore"

    run --separate-stderr "$SCRIPT" --list "$CHART"
    [[ $status -eq 0 ]]
    [[ $output == 'two' ]]
    [[ $stderr == *'foo/one: Takes too long.'* ]]

    run --separate-stderr "$SCRIPT" --auto --suite one --list "$CHART"
    [[ $status -eq 0 ]]
    [[ $output == 'one' ]]
}

@test 'skips an ignored chart only in the automatic mode' {
    create_suite one
    touch "$TESTS/.functestignore"

    run --separate-stderr "$SCRIPT" --auto --list "$CHART"
    [[ $status -eq 0 ]]
    [[ -z $output ]]
    [[ $stderr == *'Skipping foo'* ]]

    run --separate-stderr "$SCRIPT" --list "$CHART"
    [[ $status -eq 0 ]]
    [[ $output == 'one' ]]
}

@test 'accepts a chart without tests only in the automatic mode' {
    run "$SCRIPT" "$CHART"
    [[ $status -eq 1 ]]

    run "$SCRIPT" --auto "$CHART"
    [[ $status -eq 0 ]]
    [[ ! -s $CALLS ]]
}

@test 'fails if the requested suite does not exist' {
    create_suite one

    run "$SCRIPT" --suite two "$CHART"

    [[ $status -eq 1 ]]
    [[ $output == *'Suite two not found'* ]]
}

@test 'runs each suite in its own cluster' {
    create_suite one
    create_suite two

    run "$SCRIPT" "$CHART"

    [[ $status -eq 0 ]]
    [[ $output == *'foo/one passed'*'foo/two passed'* ]]
    [[ $(grep --count 'k3d cluster create' "$CALLS") -eq 2 ]]
    [[ $(grep 'k3d cluster create' "$CALLS" | cut --delimiter ' ' --fields 4 | sort --unique | wc --lines) -eq 2 ]]
    # Once before and once after the tests
    [[ $(grep --count 'k3d cluster delete' "$CALLS") -eq 4 ]]
}

@test 'uses names of clusters accepted by K3d' {
    create_suite a-very-long-name-of-the-suite

    run "$SCRIPT" "$CHART"

    [[ $status -eq 0 ]]
    name=$(grep 'k3d cluster create' "$CALLS" | cut --delimiter ' ' --fields 4)
    [[ ${#name} -le 32 && $name =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]]
}

@test 'uses the K3d configuration only if it is not empty' {
    create_suite one
    export K3S_IMAGE='rancher/k3s:default'

    run "$SCRIPT" "$CHART"
    [[ $status -eq 0 ]]
    grep --quiet -e '--image rancher/k3s:default' "$CALLS"
    run ! grep --quiet -e '--config' "$CALLS"

    echo 'image: rancher/k3s:custom' > "$TESTS/one/k3d.yaml"
    : > "$CALLS"

    run "$SCRIPT" "$CHART"
    [[ $status -eq 0 ]]
    grep --quiet -e "--config $TESTS/one/k3d.yaml" "$CALLS"
    run ! grep --quiet -e '--image' "$CALLS"
}

@test 'installs releases only if there are any' {
    create_suite one
    echo '# Nothing' > "$TESTS/one/helmfile.yaml"

    run "$SCRIPT" "$CHART"
    [[ $status -eq 0 ]]
    run ! grep --quiet '^helmfile' "$CALLS"

    echo 'releases: []' > "$TESTS/one/helmfile.yaml"

    run "$SCRIPT" "$CHART"
    [[ $status -eq 0 ]]
    grep --quiet '^helmfile --file helmfile.yaml sync --wait$' "$CALLS"
}

@test 'fails and deletes the cluster if a test fails' {
    create_suite one
    create_suite two
    printf '@test "fails" {\n    false\n}\n' > "$TESTS/one/foo.bats"

    run "$SCRIPT" "$CHART"

    [[ $status -eq 1 ]]
    [[ $output == *'foo/one failed'*'foo/two passed'* ]]
    [[ $(tail --lines 1 "$CALLS") == 'k3d cluster delete'* ]]
}

@test 'fails if the cluster cannot be created' {
    create_suite one

    K3D_ERROR='true' run "$SCRIPT" "$CHART"

    [[ $status -eq 1 ]]
    [[ $output == *'foo/one failed'* ]]
    [[ $output != *'ok 1'* ]]
}

@test 'fails if the cluster does not get ready' {
    create_suite one

    KUBECTL_ERROR='true' READY_TIMEOUT=0 run "$SCRIPT" "$CHART"

    [[ $status -eq 1 ]]
    [[ $output == *'not ready'* ]]
}

@test 'does not run the tests if the installation fails' {
    create_suite one
    echo 'releases: []' > "$TESTS/one/helmfile.yaml"

    HELMFILE_ERROR='true' run "$SCRIPT" "$CHART"

    [[ $status -eq 1 ]]
    [[ $output != *'ok 1'* ]]
}

@test 'fails without any Bats file' {
    create_suite one
    rm "$TESTS/one/foo.bats"

    run "$SCRIPT" "$CHART"

    [[ $status -eq 1 ]]
    [[ $output == *'No Bats tests'* ]]
}

@test 'keeps the cluster if requested' {
    create_suite one

    run "$SCRIPT" --keep "$CHART"

    [[ $status -eq 0 ]]
    [[ $(tail --lines 1 "$CALLS") != 'k3d cluster delete'* ]]
    [[ $output == *'Keeping the cluster'* ]]
}
