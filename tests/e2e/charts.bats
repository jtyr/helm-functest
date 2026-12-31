#!/usr/bin/env bats

# Run the Docker image defined by the IMAGE variable against the test charts

bats_require_minimum_version 1.5.0

function setup() {
    cd "$BATS_TEST_DIRNAME/../.." || exit

    unset CI GITHUB_ACTIONS
}

function functest() {
    run ./scripts/tasks.sh functest "$@"
    echo "$output"
}

@test 'multiple suites: runs all but the ignored one' {
    functest --auto tests/charts/multiple-suites

    [[ $status -eq 0 ]]
    [[ $output == *'Skipping multiple-suites/ignored: Runs only when requested.'* ]]
    [[ $output == *'multiple-suites/default passed'*'multiple-suites/scaled passed'* ]]
    [[ $output != *'Testing multiple-suites/ignored'* ]]
}

@test 'multiple suites: runs the ignored one when requested' {
    functest --auto --suite ignored tests/charts/multiple-suites

    [[ $status -eq 0 ]]
    [[ $output == *'multiple-suites/ignored passed'* ]]
    [[ $output != *'Testing multiple-suites/default'* ]]
}

@test 'single suite: runs it' {
    functest --auto tests/charts/single-suite

    [[ $status -eq 0 ]]
    [[ $output == *'single-suite passed'* ]]
}

@test 'single ignored suite: skips it in the automatic mode' {
    functest --auto tests/charts/single-suite-ignored

    [[ $status -eq 0 ]]
    [[ $output == *'Skipping single-suite-ignored: Runs only when requested.'* ]]
    [[ $output != *'Testing'* ]]
}

@test 'single ignored suite: runs it when requested' {
    functest tests/charts/single-suite-ignored

    [[ $status -eq 0 ]]
    [[ $output == *'single-suite-ignored passed'* ]]
}

@test 'failing suite: continues with the other suite and prints debug in the CI' {
    export CI='true'

    functest --auto tests/charts/failing-suite

    [[ $status -eq 1 ]]
    [[ $output == *'not ok 1 does not restart the container'* ]]
    [[ $output == *'Logs of default/hello-'*'Something went wrong'* ]]
    [[ $output == *'failing-suite/failing failed'*'failing-suite/passing passed'* ]]
}

@test 'failing suite: does not print debug outside of the CI' {
    functest --suite failing tests/charts/failing-suite

    [[ $status -eq 1 ]]
    [[ $output == *'not ok 1 does not restart the container'* ]]
    [[ $output != *'Something went wrong'* ]]
    [[ $output == *'Use the --keep option'* ]]
}
