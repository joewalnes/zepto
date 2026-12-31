#!/usr/bin/env bash
# QA-FILE-014 / QA-REG-239: Save during VCS diff updates gutter
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-FILE-014: Save with VCS gutter"

qa_git_repo
echo "original line" > test.txt
git add test.txt
# Require an explicit identity even on developer machines that infer one.
GIT_CONFIG_GLOBAL=/dev/null git -c user.useConfigOnly=true commit -q -m "init"

qa_start "$QA_PROJECT_DIR/test.txt"

# Make an edit
qa_keys "end"
qa_send " modified"

# Save
qa_keys "ctrl-s"
sleep 0.5

# File saved, editor alive
qa_assert_file_contains "$QA_PROJECT_DIR/test.txt" '^original line modified$' "edit saved to the tracked file"
qa_alive && qa_pass "editor alive after save in git repo" || qa_fail "editor crashed"

qa_keys "ctrl-q"
qa_summary
