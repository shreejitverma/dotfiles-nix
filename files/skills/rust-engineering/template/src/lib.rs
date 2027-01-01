//! Core logic of `{{project-name}}`. The binary only parses arguments and prints.

use std::num::ParseIntError;

/// Adds two integers given as text.
///
/// # Errors
///
/// Returns [`AddError`] when an input is not an integer or the sum overflows.
///
/// # Examples
///
/// ```
/// assert_eq!({{crate_name}}::add("2", "40"), Ok(42));
/// ```
pub fn add(left: &str, right: &str) -> Result<i64, AddError> {
    let left: i64 = left.parse().map_err(AddError::NotAnInteger)?;
    let right: i64 = right.parse().map_err(AddError::NotAnInteger)?;
    left.checked_add(right).ok_or(AddError::Overflow)
}

/// Why [`add`] failed.
#[derive(Debug, Clone, PartialEq, Eq)]
#[non_exhaustive]
pub enum AddError {
    /// An input was not an integer.
    NotAnInteger(ParseIntError),
    /// The sum does not fit in an `i64`.
    Overflow,
}

impl std::fmt::Display for AddError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::NotAnInteger(source) => write!(f, "not an integer: {source}"),
            Self::Overflow => f.write_str("the sum is too large"),
        }
    }
}

impl std::error::Error for AddError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::NotAnInteger(source) => Some(source),
            Self::Overflow => None,
        }
    }
}
