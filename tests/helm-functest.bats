#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

function setup() {
    SCRIPT="$BATS_TEST_DIRNAME/../scripts/helm-functest.sh"
    PATH="$BATS_TEST_DIRNAME/mocks:$PATH"

    export CALLS="$BATS_TEST_TMPDIR/calls"
    export CHART="$BATS_TEST_TMPDIR/foo"
    export TESTS="$CHART/tests/functest"
    unset CI GITHUB_ACTIONS K3S_IMAGE K3D_ERROR HELMFILE_ERROR KUBECTL_ERROR

    mkdir --parents "$TESTS"
    touch "$CALLS"
    echo 'name: foo' > "$CHART/Chart.yaml"
}

# Create the K3d configuration of a suite with the given name of the cluster.
function create_config() {
    printf 'metadata:\n  name: %s\n' "$2" > "$TESTS/$1/k3d.yaml"
}

# Create a suite with a passing test. The `.` creates the only suite.
function create_suite() {
    mkdir --parents "$TESTS/$1"
    create_config "$1" "functest-foo${1:+-${1//./only}}"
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

@test 'skips the only suite if it is ignored only in the automatic mode' {
    create_suite .
    echo 'Takes too long.' > "$TESTS/.functestignore"

    run --separate-stderr "$SCRIPT" --auto --list "$CHART"
    [[ $status -eq 0 ]]
    [[ -z $output ]]
    [[ $stderr == *'Skipping foo: Takes too long.'* ]]

    run --separate-stderr "$SCRIPT" --list "$CHART"
    [[ $status -eq 0 ]]
    [[ $output == '.' ]]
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

@test 'uses the name of the cluster from the K3d configuration' {
    create_suite one

    run "$SCRIPT" "$CHART"

    [[ $status -eq 0 ]]
    grep --quiet "^k3d cluster create functest-foo-one --config $TESTS/one/k3d.yaml" "$CALLS"
}

@test 'refuses a wrong name of the cluster and continues' {
    create_suite one
    create_suite two

    for name in '' foo-one functest- functest-Foo functest-foo- functest-too-long-name-of-the-cluster; do
        create_config one "$name"
        : > "$CALLS"

        run "$SCRIPT" "$CHART"

        [[ $status -eq 1 ]]
        [[ $output == *'Suggested name: functest-foo-one'* ]]
        [[ $output == *'foo/one failed'*'foo/two passed'* ]]
        [[ $(grep --count 'k3d cluster create' "$CALLS") -eq 1 ]]
    done
}

@test 'refuses a name of the cluster used by another suite' {
    create_suite one
    create_suite two
    create_config two functest-foo-one

    run "$SCRIPT" "$CHART"

    [[ $status -eq 1 ]]
    [[ $output == *'already used by another suite'* ]]
    [[ $output == *'foo/one passed'*'foo/two failed'* ]]
}

@test 'suggests names which fit into the limit' {
    # shellcheck source=scripts/helm-functest.sh
    source "$SCRIPT"
    long='a-very-long-name-of-something'

    [[ $(suggest_name foo .) == 'functest-foo' ]]
    [[ $(suggest_name foo one) == 'functest-foo-one' ]]
    [[ $(suggest_name foo "$long") =~ ^functest-foo-[0-9a-f]{6}$ ]]
    [[ $(suggest_name "$long" .) =~ ^functest-[0-9a-f]{6}$ ]]
    [[ $(suggest_name "$long" one) =~ ^functest-[0-9a-f]{6}-one$ ]]
    [[ $(suggest_name "$long" "$long") =~ ^functest-[0-9a-f]{6}-[0-9a-f]{6}$ ]]
}

@test 'uses the default K3s image only if there is no other' {
    create_suite one
    export K3S_IMAGE='rancher/k3s:default'

    run "$SCRIPT" "$CHART"
    [[ $status -eq 0 ]]
    grep --quiet -e '--image rancher/k3s:default' "$CALLS"

    echo 'image: rancher/k3s:custom' >> "$TESTS/one/k3d.yaml"
    : > "$CALLS"

    run "$SCRIPT" "$CHART"
    [[ $status -eq 0 ]]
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

@test 'prints debug only in the CI' {
    create_suite one
    printf '@test "fails" {\n    false\n}\n' > "$TESTS/one/foo.bats"

    run "$SCRIPT" "$CHART"
    [[ $status -eq 1 ]]
    [[ $output != *'Events'* ]]

    CI='true' run "$SCRIPT" "$CHART"
    [[ $status -eq 1 ]]
    [[ $output == *'Events'* ]]
    [[ $output != *'::group::'* ]]

    CI='true' GITHUB_ACTIONS='true' run "$SCRIPT" "$CHART"
    [[ $status -eq 1 ]]
    [[ $output == *'::group::Events'*'::endgroup::'* ]]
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
