use crate::{
    Case, Error, ErrorCode, LOWER, Options, UPPER, add_prefix, is_separator, split_key, strip_prefix, validate,
};

/// Format raw user input as a key: drop whitespace, apply the letter case
/// and put hyphens between groups. Partial input is fine, and characters
/// outside the alphabet are kept so [`validate`] can flag them. With
/// [`Options::groups`], input beyond that many groups is dropped.
/// [`Case::Auto`] formats as uppercase. The same as `formatInput` in the
/// npm package.
///
/// ```
/// # use base32_key::{format_input, Options};
/// assert_eq!(format_input("222et3zz", &Options::default())?, "222ET-3ZZ");
/// assert_eq!(format_input("lc222et3zzgn", &Options::default().prefix("LC"))?, "LC-222ET-3ZZGN");
/// # Ok::<(), base32_key::Error>(())
/// ```
///
/// # Errors
///
/// Only [`ErrorCode::InvalidOptions`].
pub fn format_input(raw: &str, options: &Options) -> Result<String, Error> {
    let prefix = options.checked_prefix()?;
    let groups = options.checked_groups()?;
    let fold = if options.case == Case::Lower { Case::Lower } else { Case::Upper };
    let mut rest = raw;
    if let Some(p) = prefix {
        let cleaned: String = raw.chars().filter(|&c| !is_separator(c)).collect::<String>().to_uppercase();
        if p.to_ascii_uppercase().starts_with(&cleaned) {
            return Ok(cleaned); // still typing the prefix
        }
        rest = strip_prefix(raw, prefix, true).unwrap_or(raw);
    }
    let mut parts = split_key(rest, options.grouped, options.checked, fold, true);
    if let Some(n) = groups {
        parts.truncate(n);
    }
    Ok(add_prefix(parts.join(if options.grouped { "-" } else { "" }), prefix))
}

/// Characters people confuse when reading or typing a key: each one maps
/// to what it may have been meant as. Same table as the npm package.
fn lookalikes(c: char) -> &'static str {
    match c {
        '2' => "Zz",
        'Z' | 'z' => "2",
        '5' => "Ss",
        'S' | 's' => "5",
        '8' => "B",
        'B' => "8",
        '6' => "Gb",
        'G' => "6C",
        'C' => "G",
        'U' => "VY",
        'V' => "UY",
        'Y' => "VU",
        'M' => "N",
        'N' => "M",
        '0' => "DQdq",
        'O' => "DQ",
        '1' => "LJ7ij",
        'I' => "LJ",
        'b' => "6",
        'g' => "9q",
        'q' => "g9",
        '9' => "gq",
        'u' => "vy",
        'v' => "uy",
        'y' => "vu",
        'm' => "n",
        'n' => "m",
        'o' => "dq",
        'l' => "ij7",
        'i' => "j",
        'j' => "i",
        _ => "",
    }
}

fn group_candidates(group: &str, alphabet: &str) -> Vec<String> {
    let chars: Vec<char> = group.chars().collect();
    let mut out: Vec<String> = Vec::new();
    let mut add = |candidate: Vec<char>| {
        let candidate: String = candidate.into_iter().collect();
        if candidate != group && !out.contains(&candidate) {
            out.push(candidate);
        }
    };
    // Two neighbouring characters typed in the wrong order.
    for i in 0..chars.len().saturating_sub(1) {
        let mut swapped = chars.clone();
        swapped.swap(i, i + 1);
        add(swapped);
    }
    // A character misread as a look-alike.
    for (i, &ch) in chars.iter().enumerate() {
        for c in lookalikes(ch).chars().filter(|&c| alphabet.contains(c)) {
            let mut replaced = chars.clone();
            replaced[i] = c;
            add(replaced);
        }
    }
    out
}

/// Suggest up to `limit` valid keys close to a mistyped one, for a "Did you
/// mean" hint. Each invalid group is repaired by swapping two neighbouring
/// characters or replacing a look-alike (2/Z, 5/S, 8/B, U/V/Y, 0/O/D/Q,
/// 1/I/L/J). The input is always normalized. Returns an empty list for a
/// valid key or when nothing close is found. Gives the same suggestions as
/// `suggest` in the npm package.
///
/// ```
/// # use base32_key::{suggest, Options};
/// assert_eq!(suggest("222TE-3ZZGN", &Options::default(), 5)?, ["222ET-3ZZGN"]);
/// # Ok::<(), base32_key::Error>(())
/// ```
///
/// # Errors
///
/// Only [`ErrorCode::InvalidOptions`], also for a `limit` of 0.
pub fn suggest(key: &str, options: &Options, limit: usize) -> Result<Vec<String>, Error> {
    if limit == 0 {
        return Err(Error::options("limit must be a positive integer, got 0"));
    }
    let prefix = options.checked_prefix()?;
    let groups = options.checked_groups()?;
    let cases: &[Case] = if options.case == Case::Auto { &[Case::Upper, Case::Lower] } else { &[options.case] };
    let separator = if options.grouped { "-" } else { "" };
    let head = prefix.map(|p| format!("{p}-")).unwrap_or_default();
    let mut results = Vec::new();
    for &case in cases {
        let opts = Options { case, normalize: true, ..options.clone() };
        let result = validate(key, &opts)?;
        if result.valid {
            return Ok(Vec::new());
        }
        if result.code == Some(ErrorCode::InvalidPrefix) {
            continue;
        }
        let formatted = format_input(key, &Options { groups: None, ..opts.clone() })?;
        let body = formatted.strip_prefix(&head).unwrap_or(&formatted);
        let parts: Vec<&str> = if options.grouped { body.split('-').collect() } else { vec![body] };
        // Changing characters cannot add or remove groups.
        if groups.is_some_and(|n| n != parts.len()) || result.invalid_groups.iter().any(|&i| i >= parts.len()) {
            continue;
        }
        let single = Options { grouped: options.grouped, checked: options.checked, case, ..Options::default() };
        let alphabet = if case == Case::Lower { LOWER } else { UPPER };
        let mut choices: Vec<Vec<String>> = Vec::new();
        for &index in &result.invalid_groups {
            let valid: Vec<String> = group_candidates(parts[index], alphabet)
                .into_iter()
                .filter(|c| validate(c, &single).is_ok_and(|v| v.valid))
                .collect();
            if valid.is_empty() {
                break;
            }
            choices.push(valid);
        }
        if choices.len() != result.invalid_groups.len() {
            continue;
        }
        combine(&choices, &mut Vec::new(), &mut |picked| {
            if results.len() >= limit {
                return false;
            }
            let mut fixed: Vec<&str> = parts.clone();
            for (&index, part) in result.invalid_groups.iter().zip(picked) {
                fixed[index] = part;
            }
            results.push(format!("{head}{}", fixed.join(separator)));
            true
        });
    }
    results.truncate(limit);
    Ok(results)
}

/// Call `emit` with every combination of one choice per list, in order,
/// until it returns false.
fn combine<'a>(
    choices: &'a [Vec<String>],
    picked: &mut Vec<&'a str>,
    emit: &mut dyn FnMut(&[&'a str]) -> bool,
) -> bool {
    let Some((first, rest)) = choices.split_first() else {
        return emit(picked);
    };
    for choice in first {
        picked.push(choice);
        let more = combine(rest, picked, emit);
        picked.pop();
        if !more {
            return false;
        }
    }
    true
}
