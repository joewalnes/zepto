#!/usr/bin/env bash
# QA-TAB-005: Closing a dirty named tab saves it
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-TAB-005: Save and close dirty tab"

# Need two tabs so ctrl-w doesn't exit the whole editor
file1=$(qa_tmpfile_nl "tab005a.txt" "file A")
file2=$(qa_tmpfile_nl "tab005b.txt" "file B")
qa_start "$file1" "$file2"
sleep 0.3

# Switch to tab 2 and make it dirty
qa_keys "alt-." 0.5
qa_send "edit" 0.5

qa_assert_expect 'editfile B' "the second tab is dirty"
qa_keys ctrl-w
qa_assert_expect 'file A' "first tab is active"
qa_assert_file_contains "$file2" '^editfile B$' "closing saved the second tab"
# The status message can still say "Saved: tab005b.txt".
qa_screen
if [[ "${QA_SCREEN%%$'\n'*}" == *tab005b* ]]; then
    qa_fail 'second tab closed'
else
    qa_pass 'second tab closed'
fi
qa_keys ctrl-q
qa_summary
