#!/bin/bash
export SONAR_PROJECT_NAME="${SONAR_PROJECT_NAME:-$(basename "$(pwd)")}"
export SONAR_GITROOT=${SONAR_GITROOT:-"$(pwd)"}
export SONAR_METRICS_PATH=${SONAR_METRICS_PATH:-"./sonar-metrics.json"}

function generate_new_findings_md() {
  local new_issues_report_json_path="$1"
  local new_hotspots_report_json_path="$2"
  local repository="$3"
  local commit_sha="$4"
  local max_findings="${5:-25}"

  # Keep PR comments useful without becoming unreadable on large changes.
  jq -rs \
    --arg repository "$repository" \
    --arg commit_sha "$commit_sha" \
    --argjson max_findings "$max_findings" '
    def md_escape:
      tostring
      | gsub("\\|"; "\\|")
      | gsub("\\*"; "\\*")
      | gsub("_"; "\\_")
      | gsub("`"; "\\`")
      | gsub("\\["; "\\[")
      | gsub("\\]"; "\\]")
      | gsub("<"; "\\<")
      | gsub(">"; "\\>");

    def file_path:
      (.component // "" | split(":") | if length > 1 then .[1] else .[0] end);

    def line_number:
      (.line // 1);

    def finding_kind:
      (.type // "SECURITY_HOTSPOT");

    def finding_severity:
      (.severity // .vulnerabilityProbability // "-");

    def finding_rule:
      (.rule // .ruleKey // "-");

    def finding_url:
      "https://github.com/\($repository)/blob/\($commit_sha)/\(file_path)#L\(line_number)";

    # Sonar enums read as shouting in a PR comment; title-case them for display.
    def humanize:
      tostring | ascii_downcase | split("_") | map((.[0:1] | ascii_upcase) + .[1:]) | join(" ");

    ((.[0] // []) + (.[1] // [])) as $findings |
    if ($findings | length) == 0 then
      ""
    else
      "#### New findings\n\n" +
      "| Type | Severity | Location | Rule | Message |\n" +
      "|------|----------|----------|------|---------|\n" +
      (
        $findings[0:$max_findings]
        | map(
          "| \(finding_kind | humanize | md_escape) | \(finding_severity | humanize | md_escape) | " +
          "[\(file_path | md_escape):\(line_number)](\(finding_url)) | " +
          "`\(finding_rule)` | \((.message // "") | md_escape) |"
        )
        | join("\n")
      ) +
      (
        if ($findings | length) > $max_findings then
          "\n\n_Showing first \($max_findings) of \($findings | length) new findings._"
        else
          ""
        end
      ) +
      "\n\n"
    end
  ' "$new_issues_report_json_path" "$new_hotspots_report_json_path"
}

function emit_github_annotations() {
  local new_issues_report_json_path="$1"
  local new_hotspots_report_json_path="$2"

  # GitHub workflow commands create line-level annotations in the check run without failing the workflow.
  jq -rs '
    def command_escape:
      tostring
      | gsub("%"; "%25")
      | gsub("\r"; "%0D")
      | gsub("\n"; "%0A");

    def property_escape:
      command_escape
      | gsub(":"; "%3A")
      | gsub(","; "%2C");

    def file_path:
      (.component // "" | split(":") | if length > 1 then .[1] else .[0] end);

    def line_number:
      (.line // 1);

    def finding_kind:
      (.type // "SECURITY_HOTSPOT");

    def finding_rule:
      (.rule // .ruleKey // "-");

    def finding_severity:
      (.severity // .vulnerabilityProbability // "-");

    # Match the summary wording so check annotations do not show raw Sonar enums.
    def humanize:
      tostring | ascii_downcase | split("_") | map((.[0:1] | ascii_upcase) + .[1:]) | join(" ");

    ((.[0] // []) + (.[1] // []))[] |
      "::warning file=\(file_path | property_escape),line=\(line_number),title=\("Scanwise \(finding_kind | humanize) (\(finding_severity | humanize)): \(finding_rule)" | property_escape)::\((.message // "") | command_escape)"
  ' "$new_issues_report_json_path" "$new_hotspots_report_json_path"
}

function generate_issues_report_md() {
  local input_json_path="$1"
  local output_md_path="$2"

  {
    echo "## Scanwise Issues Report: $SONAR_PROJECT_NAME"
    echo "| Type | Severity | File | Line | Effort | Author | Rule | Message |"
    echo "|------|----------|------|------|--------|--------|------|---------|"
    jq -r '
      .[] |
      "| \(.type) | \(.severity) | \(.component | split(":")[1] | gsub("_"; "\\_")) | \(.line // "-") | " +
      "\(.effort) | \(.author | gsub("_"; "\\_")) | \(.rule) | " +
      (.message
        | gsub("\\|"; "\\|")
        | gsub("\\*"; "\\*")
        | gsub("_"; "\\_")
        | gsub("`"; "\\`")
        | gsub("\\["; "\\[")
        | gsub("\\]"; "\\]")
        | gsub("<"; "\\<")
        | gsub(">"; "\\>")
      ) + " |"
    ' "${input_json_path}"
  } > "${output_md_path}"
}

function generate_hotspots_report_md() {
  local input_json_path="$1"
  local output_md_path="$2"
  
  {
    echo "## Scanwise Security Hotspots Report: $SONAR_PROJECT_NAME";
    echo "| Category | Vuln. Probability | File | Line | Author | Rule | Message |";
    echo "|----------|-------------------|------|------|--------|------|---------|";
    jq -r '
      .[] |
      "| \(.securityCategory) | \(.vulnerabilityProbability) | \(.component | split(":")[1] | gsub("_"; "\\_")) | \(.line // "-") | \(.author | gsub("_"; "\\_")) | \(.ruleKey) | " +
      (.message
        | gsub("\\|"; "\\|")
        | gsub("\\*"; "\\*")
        | gsub("_"; "\\_")
        | gsub("`"; "\\`")
        | gsub("\\["; "\\[")
        | gsub("\\]"; "\\]")
        | gsub("<"; "\\<")
        | gsub(">"; "\\>")
      ) + " |"
    ' "${input_json_path}";
  } > "${output_md_path}"
}

function format_number() {
  local value="$1"

  # Missing Sonar measures should render as a dash instead of an empty table cell.
  if ! [[ "$value" =~ ^[0-9]+$ ]]; then
    echo "${value:--}"
    return
  fi

  # Group digits portably; printf's thousands flag depends on the runner locale.
  local formatted=""
  while [ ${#value} -gt 3 ]; do
    formatted=",${value: -3}${formatted}"
    value="${value:0:${#value}-3}"
  done
  echo "${value}${formatted}"
}

function format_rating() {
  local rating="$1"
  local grades="ABCDE"
  local rounded

  # Sonar ratings are 1.0-5.0; show the same A-E letter grades users see in SonarQube.
  if ! [[ "$rating" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    echo "-"
    return
  fi

  rounded=$(printf "%.0f" "$rating")
  if [ "$rounded" -lt 1 ] || [ "$rounded" -gt 5 ]; then
    echo "-"
    return
  fi

  echo "${grades:$((rounded - 1)):1}"
}

function format_new_code_period() {
  local period="$1"
  local amount
  local unit

  # PR runs diff against the base commit, so there is no age window to describe.
  if [ "$period" = "" ]; then
    echo "New code in this pull request"
    return
  fi

  # Translate simple Sonar periods (30d, 2w, 1m, 1y) into words; show anything else verbatim.
  if [[ "$period" =~ ^([0-9]+)([dwmy])$ ]]; then
    amount="${BASH_REMATCH[1]}"
    case "${BASH_REMATCH[2]}" in
      d) unit="day" ;;
      w) unit="week" ;;
      m) unit="month" ;;
      y) unit="year" ;;
    esac
    if [ "$amount" != "1" ]; then
      unit="${unit}s"
    fi
    echo "New code (last ${amount} ${unit})"
  else
    echo "New code (last ${period})"
  fi
}

function format_percent() {
  local value="$1"

  if [ "$value" = "" ] || [ "$value" = "null" ]; then
    echo "-"
  else
    echo "${value}%"
  fi
}

function generate_scanwise_analysis_summary_md() {
  local new_issues_report_json_path="$1"
  local new_hotspots_report_json_path="$2"
  local new_code_reports_link="$3"
  local overall_code_reports_link="$4"
  local repository="${5:-}"
  local commit_sha="${6:-}"
  local new_code_period="${7:-}"
  local new_findings_md=""

  # Extract metrics for New Code
  local new_code_smells=$(jq '[.[] | select(.type == "CODE_SMELL")] | length' "$new_issues_report_json_path")
  local new_bugs=$(jq '[.[] | select(.type == "BUG")] | length' "$new_issues_report_json_path")
  local new_vulnerabilities=$(jq '[.[] | select(.type == "VULNERABILITY")] | length' "$new_issues_report_json_path")
  local new_security_hotspots=$(jq 'length' "$new_hotspots_report_json_path")
  local new_total=$((new_code_smells + new_bugs + new_vulnerabilities + new_security_hotspots))

  # Load Scanwise JSON Metrics Report
  local overall_metrics_json=$(cat "${SONAR_GITROOT}/${SONAR_METRICS_PATH}")

  measure() {
    echo "$overall_metrics_json" | jq -r --arg metric "$1" '.component.measures[] | select(.metric == $metric) | .value'
  }

  # Extract Metrics for Overall Code
  local name=$(echo "$overall_metrics_json" | jq -r '.component.name')
  local ncloc=$(measure ncloc)
  local code_smells=$(measure code_smells)
  local bugs=$(measure bugs)
  local vulnerabilities=$(measure vulnerabilities)
  local security_hotspots=$(measure security_hotspots)
  local sqale_rating=$(measure sqale_rating)
  local reliability_rating=$(measure reliability_rating)
  local security_rating=$(measure security_rating)
  local security_review_rating=$(measure security_review_rating)
  local coverage=$(measure coverage)
  local duplicated_lines_density=$(measure duplicated_lines_density)
  local quality_gate_status=$(echo "$overall_metrics_json" | jq -r '.component.measures[] | select(.metric == "quality_gate_details") | .value | fromjson | .level')

  # The hidden marker identifies the sticky PR comment; the title text stays as a fallback for older comments.
  local summary="<!-- scanwise-summary -->\n## Scanwise Analysis Summary: $name\n\n"

  # GitHub alert blocks give the gate a clear colored status without decorative emoji.
  if [ "$quality_gate_status" = "OK" ]; then
    summary="$summary> [!TIP]\n> **Quality Gate passed**\n\n"
  else
    summary="$summary> [!CAUTION]\n> **Quality Gate failed**\n\n"
  fi

  summary="$summary### $(format_new_code_period "$new_code_period")\n\n"
  summary="$summary| Bugs | Vulnerabilities | Code Smells | Security Hotspots |\n"
  summary="$summary|-----:|----------------:|------------:|------------------:|\n"
  summary="$summary| $new_bugs | $new_vulnerabilities | $new_code_smells | $new_security_hotspots |\n\n"

  if [ "$new_total" -eq 0 ]; then
    summary="${summary}No new issues or security hotspots introduced.\n\n"
  elif [ "$repository" != "" ] && [ "$commit_sha" != "" ]; then
    # Link every new issue to the exact source line so the PR comment is actionable even without artifacts.
    new_findings_md=$(generate_new_findings_md "$new_issues_report_json_path" "$new_hotspots_report_json_path" "$repository" "$commit_sha")
    if [ "$new_findings_md" != "" ]; then
      # Command substitution trims trailing newlines, so add spacing here before the next summary section.
      summary="$summary${new_findings_md}\n\n"
    fi
  fi

  if [ "$new_code_reports_link" != "" ]; then
    summary="${summary}[Download new code reports](${new_code_reports_link})\n\n"
  fi

  # In PRs the change-specific findings matter most, so tuck repository-wide stats behind a toggle.
  if [ "$new_code_period" = "" ]; then
    summary="$summary<details>\n<summary><strong>Overall code</strong></summary>\n\n"
  else
    summary="$summary### Overall code\n\n"
  fi
  summary="$summary| Metric | Value | Rating |\n"
  summary="$summary|--------|------:|:------:|\n"
  summary="$summary| Bugs | $(format_number "$bugs") | $(format_rating "$reliability_rating") |\n"
  summary="$summary| Vulnerabilities | $(format_number "$vulnerabilities") | $(format_rating "$security_rating") |\n"
  summary="$summary| Code Smells | $(format_number "$code_smells") | $(format_rating "$sqale_rating") |\n"
  summary="$summary| Security Hotspots | $(format_number "$security_hotspots") | $(format_rating "$security_review_rating") |\n"
  summary="$summary| Coverage | $(format_percent "$coverage") | |\n"
  summary="$summary| Duplications | $(format_percent "$duplicated_lines_density") | |\n"
  summary="$summary| Lines of Code | $(format_number "$ncloc") | |\n\n"

  if [ "$new_code_period" = "" ]; then
    summary="$summary</details>\n\n"
  fi

  if [ "$overall_code_reports_link" != "" ]; then
    summary="${summary}[Download overall reports](${overall_code_reports_link})\n\n"
  fi

  if [ "$commit_sha" != "" ]; then
    summary="${summary}<sub>Analyzed commit ${commit_sha:0:7} with Scanwise</sub>"
  else
    summary="${summary}<sub>Analyzed with Scanwise</sub>"
  fi

  printf "%b" "$summary"
}

"$@"
