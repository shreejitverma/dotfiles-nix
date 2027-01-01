//! Behavior of the public API.

use {{crate_name}}::{AddError, add};

#[test]
fn adds_negative_and_positive() {
    assert_eq!(add("-2", "44"), Ok(42));
}

#[test]
fn overflow_is_an_error_and_never_wraps() {
    assert_eq!(add("9223372036854775807", "1"), Err(AddError::Overflow));
}

#[test]
fn text_is_rejected() {
    assert!(matches!(add("two", "40"), Err(AddError::NotAnInteger(_))));
}

#[test]
fn errors_explain_themselves_and_keep_their_cause() {
    let Err(error) = add("two", "40") else {
        panic!("text must be rejected");
    };
    assert_eq!(
        error.to_string(),
        "not an integer: invalid digit found in string"
    );
    assert!(std::error::Error::source(&error).is_some());
    assert_eq!(AddError::Overflow.to_string(), "the sum is too large");
}
