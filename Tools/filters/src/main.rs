use adblock::{content_blocking::CbRuleEquivalent, lists::{FilterSet, ParseOptions, ParsedLine, parse_filter}};
use serde_json::{json, Value};
use std::{collections::BTreeMap, env, fs};

fn compile(texts: &[String]) -> (Value, Value) {
    let mut set = FilterSet::new(true);
    let mut parsed = 0usize;
    let mut candidates = 0usize;
    let mut unsupported = BTreeMap::<String, usize>::new();
    let mut parse_errors = BTreeMap::<String, usize>::new();
    for text in texts {
        set.add_filter_list(text.clone(), ParseOptions::default());
        for line in text.lines() {
            let line = line.trim();
            if line.is_empty() || line.starts_with('!') || line.starts_with('[') { continue; }
            candidates += 1;
            match parse_filter(line, true, ParseOptions::default()) {
                Ok(filter) => {
                    parsed += 1;
                    // Conversion is performed by Brave, including badfilter suppression and
                    // exception ordering. This pass only inventories representability gaps.
                    if matches!(&filter, ParsedLine::Network(f) if f.is_badfilter()) {
                        *unsupported.entry("BadfilterDirectiveSuppressed".into()).or_default() += 1;
                        continue;
                    }
                    if let Err(error) = CbRuleEquivalent::try_from(filter) {
                        *unsupported.entry(format!("{error:?}")).or_default() += 1;
                    }
                }
                Err(error) => { *parse_errors.entry(format!("{error:?}")).or_default() += 1; }
            }
        }
    }
    let (rules, used) = set.into_content_blocking().expect("debug mode is required");
    let stats = json!({
        "candidate_source_lines": candidates, "parsed_source_lines": parsed,
        "converted_source_lines": used.len(), "output_rules": rules.len(),
        "unconverted_source_lines": candidates - used.len(),
        "conversion_failure_reasons": unsupported, "parse_failure_reasons": parse_errors,
        "count_note": "Duplicate source lines count separately; output can split rules and adds Brave's first-party document exception. Unconverted includes parser failures and badfilter suppression; representability reasons are diagnostic, not an independent parser."
    });
    let mut rules = serde_json::to_value(rules).unwrap();
    // Upstream resource types use HashSet iteration. Trigger array order has no
    // semantic meaning; canonicalize only those arrays, never rule order.
    for rule in rules.as_array_mut().unwrap() {
        for value in rule["trigger"].as_object_mut().unwrap().values_mut() {
            if let Some(values) = value.as_array_mut() {
                values.sort_by(|a, b| a.as_str().unwrap().cmp(b.as_str().unwrap()));
            }
        }
    }
    (rules, stats)
}

fn main() {
    let args: Vec<String> = env::args().collect();
    assert!(args.len() >= 5, "usage: compiler OUTPUT_JSON STATS_JSON INPUT_LIST INPUT_LIST...");
    let texts: Vec<String> = args[3..].iter().map(|path| fs::read_to_string(path).expect("read list")).collect();
    let (rules, stats) = compile(&texts);
    fs::write(&args[1], serde_json::to_vec(&rules).unwrap()).expect("write rules");
    fs::write(&args[2], serde_json::to_vec_pretty(&stats).unwrap()).expect("write stats");
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn exceptions_follow_block_rules_across_lists() {
        let (rules, _) = compile(&["@@||allowed.example^".into(), "||ads.example^$third-party\nexample.org##.advert".into()]);
        let rules = rules.as_array().unwrap();
        let block = rules.iter().position(|v| v["action"]["type"] == "block").unwrap();
        let exception = rules.iter().position(|v| v["action"]["type"] == "ignore-previous-rules").unwrap();
        assert!(block < exception);
        assert!(rules.iter().any(|v| v["action"]["type"] == "css-display-none"));
    }
    #[test]
    fn unordered_trigger_sets_are_canonical() {
        let input = vec!["||ads.example^$~stylesheet".to_string()];
        let (first, _) = compile(&input);
        for _ in 0..8 { assert_eq!(first, compile(&input).0); }
        let types = first[0]["trigger"]["resource-type"].as_array().unwrap();
        let mut sorted = types.clone();
        sorted.sort_by(|a, b| a.as_str().unwrap().cmp(b.as_str().unwrap()));
        assert_eq!(*types, sorted);
    }
    #[test]
    fn unsupported_scriptlets_are_reported() {
        let (_, stats) = compile(&["example.org##+js(set, foo, bar)\n||ads.example^".into()]);
        assert_eq!(stats["unconverted_source_lines"], 1);
        assert_eq!(stats["conversion_failure_reasons"]["ScriptletInjectionsNotSupported"], 1);
    }
}
