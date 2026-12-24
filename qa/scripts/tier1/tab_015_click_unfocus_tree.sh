#!/usr/bin/env bash
# QA-TAB-015: Click a tab unfocuses tree
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-TAB-015: Tab click unfocuses tree"

qa_project
echo "hello world" > tab015.txt
qa_start --tree tab015.txt

# Focus the tree with Ctrl+B or palette
qa_keys "ctrl-b"
sleep 0.3

# The tree can also show the filename. Click the rightmost occurrence
# on row one, counting Unicode characters rather than UTF-8 bytes.
qa_assert_expect "back" "tree has focus"
tab_x=$(perl -CS -ne 'print 1 + rindex($_, "tab015.txt"); exit' <<< "$QA_SCREEN")
hangon mouse-click "$QA_SESSION" --x "$tab_x" --y 1
sleep 0.3

# Should be focused on editor, not tree — type and check
qa_send "X"
qa_assert_expect "Xhello world" "typing works after clicking tab (editor focused)"

qa_keys "ctrl-q"
sleep 0.2
qa_send "n"
qa_summary
