# shellcheck shell=bash disable=SC2154  # sourced from test-guardrails.sh, section 14
# Both trees already contain output.txt, two state files and STDERR.0000.
stream_pid="(PID.TID 0000.0001)"
stream_user="$stream_pid           User time:"
stream_date="$stream_pid // Build date:        Tue Nov 27 13:58:15 EST 2018"
stream_line="$stream_user   1.7500000000000000"
stream_other="$stream_user  1.09979999251663685E-002"
stream_left="$tmp/ref/output.txt"
stream_right="$tmp/cand/output.txt"
cp "$stream_left" "$tmp/stream-base"

# Put a stable monitor record after the line under test.
stream_case() {
  printf '%s\n%%MON stable\n' "$2" > "$stream_left"
  printf '%s\n%%MON stable\n' "$3" > "$stream_right"
  expect_compare "$1" 1 "output.txt  line 1 differs:"
  cp "$stream_left" "$stream_right"
}

for stream_field in "          User time" "        System time" "    Wall clock time"; do
  stream_key="$stream_pid $stream_field:"
  printf '%s   0.0000000000000000\n' "$stream_key" > "$tmp/ref/STDERR.0000"
  printf '%s  2.30000000000000000E-003\n' "$stream_key" > "$tmp/cand/STDERR.0000"
  expect_compare "$stream_field numeric value" 0 "4 files identical."
  printf '%s  0.\n' "$stream_key" > "$tmp/ref/STDERR.0000"
  expect_compare "$stream_field with a trailing decimal point" 0 "4 files identical."
  cp "$tmp/ref/STDERR.0000" "$tmp/cand/STDERR.0000"
  stream_case "$stream_field with extra text" "$stream_key   1.0" "$stream_key   1.0 warning"
done
for stream_field in user host date; do
  stream_key="$stream_pid // Build $stream_field:        "
  stream_a="fixture-a" stream_b="fixture-b"
  if [ "$stream_field" = date ]; then
    stream_a="Tue Nov 27 13:58:15 EST 2018" stream_b="Fri Dec  7 04:17:02 AM UTC 2018"
  fi
  echo "$stream_key$stream_a" > "$tmp/ref/STDERR.0000"
  echo "$stream_key$stream_b" > "$tmp/cand/STDERR.0000"
  expect_compare "build $stream_field value" 0 "4 files identical."
  cp "$tmp/ref/STDERR.0000" "$tmp/cand/STDERR.0000"
  stream_case "build $stream_field with a monitor" "$stream_key%MON 1" "$stream_key%MON 2"
  stream_case "build $stream_field with trailing text" "$stream_key$stream_a" "$stream_key$stream_b warning"
done

stream_case "message instead of timer" "$stream_line" warning
stream_case "timer instead of message" warning "$stream_line"
stream_case "timer and build identity" "$stream_line" "$stream_date"
stream_case "timer labels" "$stream_line" "$stream_pid         System time:   1.0"
stream_case "build labels" "$stream_pid // Build user:        foo" "$stream_pid // Build host:        foo"
stream_case "timer pid" "$stream_line" "${stream_line/0000./0002.}"
stream_case "build tid" "$stream_date" "${stream_date/0001/0002}"
stream_case "embedded timer" "message: $stream_line" "message: $stream_other"
stream_case "embedded date" "message: $stream_date" "message: ${stream_date/2018/2019}"
stream_case "non-numeric timer" "$stream_user   NaN" "$stream_user   None"
stream_case "invalid timer without digits" "$stream_user   ." "$stream_user   0."
stream_case "invalid date" "$stream_date" "${stream_date/Nov/Bad}"
stream_case "empty build value" "$stream_pid // Build user:        " "$stream_pid // Build user:        foo"
stream_case "timer counts" "$stream_pid          No. starts:  1" "$stream_pid          No. starts:  2"
stream_case "invalid bytes" $'a\377' $'a\376'
stream_case "ordinary message" hello goodbye
expect_accept "compare: first line and both messages" grep -Fxq \
  "  output.txt  line 1 differs: expected b'hello\n', got b'goodbye\n'" <<< "$out"

printf '%%MON stable\n%s\n' "$stream_line" > "$stream_left"
printf '%%MON stable\n%s' "$stream_other" > "$stream_right"
expect_compare "timer with missing final newline" 1 "output.txt  line 2 differs:"
printf '%%MON stable\n%s' "$stream_line" > "$stream_right"
expect_compare "missing final newline alone" 1 "output.txt  line 2 differs:"
printf '%%MON stable\n' > "$stream_right"
expect_compare "one line short" 1 "output.txt  line 2 differs:
got <EOF>"
cp "$tmp/stream-base" "$stream_left"
cp "$stream_left" "$stream_right"
echo "last" >> "$stream_right"
expect_compare "one line too many" 1 "output.txt  line 5 differs: expected <EOF>, got b'last\n'"
cp "$stream_left" "$stream_right"

rm "$tmp/"{ref,cand}/STDERR.0000
for stream_file in stderr.txt STDOUT.0000 STDERR.0000 nest/output.txt nest/stderr.txt nest/STDOUT.1 nest/STDERR.2; do
  echo "$stream_line" > "$tmp/ref/$stream_file"
  echo "$stream_other" > "$tmp/cand/$stream_file"
  expect_compare "timing in $stream_file" 0 "4 files identical."
  echo "warning" >> "$tmp/cand/$stream_file"
  expect_compare "warning in $stream_file" 1 "$stream_file  line 2 differs: expected <EOF>, got b'warning\n'"
  rm "$tmp/"{ref,cand}/"$stream_file"
done
for stream_file in output.txt.1 stderr.txt.1 STDOUTx0000 STDERR STDOUT; do
  echo "$stream_line" > "$tmp/ref/$stream_file"
  echo "$stream_other" > "$tmp/cand/$stream_file"
  expect_compare "ordinary $stream_file" 1 "$stream_file  file differs byte-for-byte"
  rm "$tmp/"{ref,cand}/"$stream_file"
done
touch "$tmp/"{ref,cand}/stderr.txt
expect_compare "empty standard error" 0 "4 files identical."
repeat_lines 21 warning > "$tmp/cand/stderr.txt"
expect_compare "stream report capped" 1 "21 differences): 4 files compared
stderr.txt  line 20 differs:
... and 1 more"
expect_accept "compare: twenty stream diagnostics" test "$(printf '%s\n' "$out" | grep -c '^  stderr.txt  line ')" -eq 20
rm "$tmp/"{ref,cand}/stderr.txt
