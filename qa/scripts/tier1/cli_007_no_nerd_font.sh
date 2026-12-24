#!/usr/bin/env bash
# QA-CLI-007: --no-nerd-font disables nerd font icons
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-CLI-007: --no-nerd-font uses standard characters"

qa_project
echo "content" > test.txt

qa_start --no-nerd-font --tree test.txt

qa_assert_expect 'test\.txt' "editor opened with --no-nerd-font"

# Decode UTF-8 before checking the Unicode private-use category (Co).
# Standard glyphs such as the tab close sign (×) are valid fallbacks.
if perl -CS -0777 -ne 'exit(/\p{Co}/ ? 1 : 0)' <<< "$QA_SCREEN"; then
    qa_pass "no nerd font icons present"
else
    qa_fail "no nerd font icons present" "Found private-use characters"
fi

qa_keys "ctrl-q"
qa_summary
