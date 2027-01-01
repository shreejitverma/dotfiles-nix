//! Behavior of the command line: output and exit status.

#![cfg(not(miri))]

use std::process::{Command, Output};

fn run(args: &[&str]) -> Output {
    Command::new(env!("CARGO_BIN_EXE_{{project-name}}"))
        .args(args)
        .output()
        .expect("the binary runs")
}

#[test]
fn prints_the_sum() {
    let output = run(&["2", "40"]);
    assert!(output.status.success());
    assert_eq!(output.stdout, b"42\n");
}

#[test]
fn a_bad_number_exits_1_and_bad_usage_exits_2() {
    assert_eq!(run(&["two", "40"]).status.code(), Some(1));
    assert_eq!(run(&["2"]).status.code(), Some(2));
}
