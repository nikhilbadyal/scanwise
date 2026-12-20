#!/bin/bash

# Unit tests for generate-summary-and-reports.sh

# Import test script
source "$(dirname "$0")/../test_utils.sh"

# Path to the script to test
GENERATE_SUMMARY_SCRIPT="$(dirname "$0")/../../generate-summary-and-reports.sh"

test_generate_issues_report_md() {
  # Create temporary files for input and output
  input_file=$(mktemp)
  output_file=$(mktemp)
  
  # Create a JSON input file with test data (array format expected by jq)
  cat > "$input_file" << EOF
[
  {
    "type": "CODE_SMELL",
    "severity": "MAJOR",
    "component": "test:src/main/java/com/example/Test.java",
    "message": "Test issue",
    "line": 10,
    "rule": "java:S1234",
    "effort": "5min",
    "author": "test@example.com"
  }
]
EOF
  
  # Execute the function to test
  export SONAR_PROJECT_NAME="tests"
  bash -c "source $GENERATE_SUMMARY_SCRIPT && generate_issues_report_md $input_file $output_file" 2>&1
  
  # Check that the output file was created and contains the expected data
  assert_file_exists "$output_file"
  content=$(cat "$output_file")
  assert_contains "$content" "## Scanwise Issues Report: tests"
  assert_contains "$content" "MAJOR"
  assert_contains "$content" "Test issue"
  
  # Clean up
  rm "$input_file" "$output_file"
  
  echo "✅ test_generate_issues_report_md passed"
}

test_generate_hotspots_report_md() {
  # Create temporary files for input and output
  input_file=$(mktemp)
  output_file=$(mktemp)
  
  # Create a JSON input file with test data (array format expected by jq)
  cat > "$input_file" << EOF
[
  {
    "vulnerabilityProbability": "MEDIUM",
    "component": "test:src/main/java/com/example/Test.java",
    "message": "Test hotspot",
    "line": 10,
    "ruleKey": "java:S1234",
    "securityCategory": "sql-injection",
    "author": "test@example.com"
  }
]
EOF
  
  # Execute the function to test
  export SONAR_PROJECT_NAME="tests"
  bash -c "source $GENERATE_SUMMARY_SCRIPT && generate_hotspots_report_md $input_file $output_file" 2>&1
  
  # Check that the output file was created and contains the expected data
  assert_file_exists "$output_file"
  content=$(cat "$output_file")
  assert_contains "$content" "## Scanwise Security Hotspots Report: tests"
  assert_contains "$content" "MEDIUM"
  assert_contains "$content" "Test hotspot"
  
  # Clean up
  rm "$input_file" "$output_file"
  
  echo "✅ test_generate_hotspots_report_md passed"
}

test_generate_new_findings_md() {
  # The PR summary should include exact clickable source locations without depending on artifacts.
  issues_file=$(mktemp)
  hotspots_file=$(mktemp)

  cat > "$issues_file" << EOF
[
  {
    "type": "VULNERABILITY",
    "severity": "CRITICAL",
    "component": "test:src/app.js",
    "message": "Avoid eval",
    "line": 4,
    "rule": "javascript:S1523"
  }
]
EOF

  cat > "$hotspots_file" << EOF
[
  {
    "vulnerabilityProbability": "HIGH",
    "component": "test:src/config.js",
    "message": "Review secret handling",
    "line": 8,
    "ruleKey": "javascript:S2068",
    "securityCategory": "auth"
  }
]
EOF

  output=$(bash -c "source $GENERATE_SUMMARY_SCRIPT && generate_new_findings_md $issues_file $hotspots_file owner/repo abc123" 2>&1)

  assert_contains "$output" "#### New findings"
  assert_contains "$output" "| Vulnerability | Critical |"
  assert_contains "$output" "| Security Hotspot | High |"
  assert_contains "$output" "[src/app.js:4](https://github.com/owner/repo/blob/abc123/src/app.js#L4)"
  assert_contains "$output" "javascript:S1523"
  assert_contains "$output" "[src/config.js:8](https://github.com/owner/repo/blob/abc123/src/config.js#L8)"

  rm "$issues_file" "$hotspots_file"

  echo "✅ test_generate_new_findings_md passed"
}

test_emit_github_annotations() {
  # GitHub annotations should point to the finding file and line while preserving the Sonar message.
  issues_file=$(mktemp)
  hotspots_file=$(mktemp)

  cat > "$issues_file" << EOF
[
  {
    "type": "CODE_SMELL",
    "severity": "MAJOR",
    "component": "test:src/app.js",
    "message": "Replace this console call",
    "line": 12,
    "rule": "javascript:S106"
  }
]
EOF

  echo "[]" > "$hotspots_file"

  output=$(bash -c "source $GENERATE_SUMMARY_SCRIPT && emit_github_annotations $issues_file $hotspots_file" 2>&1)

  assert_contains "$output" "::warning file=src/app.js,line=12,title=Scanwise Code Smell (Major)%3A javascript%3AS106::Replace this console call"

  rm "$issues_file" "$hotspots_file"

  echo "✅ test_emit_github_annotations passed"
}

test_generate_scanwise_analysis_summary_spacing() {
  # The sticky PR comment should keep the new-findings table visually separate from the overall section.
  tmp_dir=$(mktemp -d)
  issues_file=$(mktemp)
  hotspots_file=$(mktemp)

  cat > "$issues_file" << EOF
[
  {
    "type": "VULNERABILITY",
    "severity": "CRITICAL",
    "component": "test:src/app.js",
    "message": "Avoid eval",
    "line": 4,
    "rule": "javascript:S1523"
  }
]
EOF

  echo "[]" > "$hotspots_file"
  cat > "$tmp_dir/sonar-metrics.json" << EOF
{
  "component": {
    "name": "tests",
    "measures": [
      {"metric": "ncloc", "value": "12345"},
      {"metric": "code_smells", "value": "1"},
      {"metric": "bugs", "value": "0"},
      {"metric": "vulnerabilities", "value": "1"},
      {"metric": "security_hotspots", "value": "0"},
      {"metric": "sqale_rating", "value": "1.0"},
      {"metric": "reliability_rating", "value": "1.0"},
      {"metric": "security_rating", "value": "1.0"},
      {"metric": "coverage", "value": "0.0"},
      {"metric": "duplicated_lines_density", "value": "0.0"},
      {"metric": "quality_gate_details", "value": "{\"level\":\"OK\"}"}
    ]
  }
}
EOF

  output=$(SONAR_GITROOT="$tmp_dir" SONAR_METRICS_PATH="sonar-metrics.json" bash -c "source $GENERATE_SUMMARY_SCRIPT && generate_scanwise_analysis_summary_md $issues_file $hotspots_file '' '' owner/repo abc123" 2>&1)

  assert_contains "$output" "## Scanwise Analysis Summary: tests"
  assert_contains "$output" "### New code in this pull request"
  assert_contains "$output" "#### New findings"
  assert_contains "$output" "<!-- scanwise-summary -->"
  assert_contains "$output" "<summary><strong>Overall code</strong></summary>"
  assert_contains "$output" "</details>"
  assert_not_contains "$output" "|<details>"
  assert_contains "$output" "> **Quality Gate passed**"
  assert_contains "$output" "| Vulnerabilities | 1 | A |"
  assert_contains "$output" "| Lines of Code | 12,345 | |"
  assert_contains "$output" "Analyzed commit abc123"

  rm -rf "$tmp_dir"
  rm "$issues_file" "$hotspots_file"

  echo "✅ test_generate_scanwise_analysis_summary_spacing passed"
}

test_generate_scanwise_analysis_summary_clean() {
  # A clean run should say so plainly, show a failed gate clearly, and render missing measures as dashes.
  tmp_dir=$(mktemp -d)
  issues_file=$(mktemp)
  hotspots_file=$(mktemp)

  echo "[]" > "$issues_file"
  echo "[]" > "$hotspots_file"
  cat > "$tmp_dir/sonar-metrics.json" << EOF
{
  "component": {
    "name": "tests",
    "measures": [
      {"metric": "ncloc", "value": "111831"},
      {"metric": "code_smells", "value": "69"},
      {"metric": "bugs", "value": "0"},
      {"metric": "vulnerabilities", "value": "11"},
      {"metric": "security_hotspots", "value": "39"},
      {"metric": "sqale_rating", "value": "1.0"},
      {"metric": "reliability_rating", "value": "1.0"},
      {"metric": "security_rating", "value": "5.0"},
      {"metric": "duplicated_lines_density", "value": "0.4"},
      {"metric": "quality_gate_details", "value": "{\"level\":\"ERROR\"}"}
    ]
  }
}
EOF

  # Branch runs pass the age window, which should be spelled out in the heading.
  output=$(SONAR_GITROOT="$tmp_dir" SONAR_METRICS_PATH="sonar-metrics.json" bash -c "source $GENERATE_SUMMARY_SCRIPT && generate_scanwise_analysis_summary_md $issues_file $hotspots_file '' '' owner/repo abc123 30d" 2>&1)

  assert_contains "$output" "### New code (last 30 days)"
  assert_contains "$output" "### Overall code"
  assert_not_contains "$output" "<details>"
  assert_contains "$output" "> [!CAUTION]"
  assert_contains "$output" "> **Quality Gate failed**"
  assert_contains "$output" "No new issues or security hotspots introduced."
  assert_not_contains "$output" "New findings"
  assert_contains "$output" "| Vulnerabilities | 11 | E |"
  assert_contains "$output" "| Security Hotspots | 39 | - |"
  assert_contains "$output" "| Coverage | - | |"
  assert_contains "$output" "| Lines of Code | 111,831 | |"

  rm -rf "$tmp_dir"
  rm "$issues_file" "$hotspots_file"

  echo "✅ test_generate_scanwise_analysis_summary_clean passed"
}

test_format_new_code_period() {
  # Period labels should read naturally for common Sonar values and fall back verbatim otherwise.
  assert_contains "$(bash -c "source $GENERATE_SUMMARY_SCRIPT && format_new_code_period ''")" "New code in this pull request"
  assert_contains "$(bash -c "source $GENERATE_SUMMARY_SCRIPT && format_new_code_period 1w")" "New code (last 1 week)"
  assert_contains "$(bash -c "source $GENERATE_SUMMARY_SCRIPT && format_new_code_period 3m")" "New code (last 3 months)"
  assert_contains "$(bash -c "source $GENERATE_SUMMARY_SCRIPT && format_new_code_period 1m2w")" "New code (last 1m2w)"

  echo "✅ test_format_new_code_period passed"
}

# Run all tests
run_tests() {
  test_generate_issues_report_md
  test_generate_hotspots_report_md
  test_generate_new_findings_md
  test_emit_github_annotations
  test_generate_scanwise_analysis_summary_spacing
  test_generate_scanwise_analysis_summary_clean
  test_format_new_code_period

  echo "✅ All generate-summary-and-reports.sh tests passed"
}

# Run tests
run_tests
