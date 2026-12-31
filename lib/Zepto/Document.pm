package Zepto::Document;
# Document: Buffer + undo/redo + dirty tracking + file metadata + VCS integration
# Provides high-level text editing operations

use strict;
use warnings;
use utf8;
use Zepto::Buffer;
use Zepto::VCS::Provider;
use Zepto::VCS::Git;  # Ensure Git provider is registered
use Zepto::Diff;
use File::Temp ();
use File::Basename qw(basename dirname);

# Undo grouping timeout in seconds (consecutive edits within this window are grouped)
use constant UNDO_GROUP_TIMEOUT => 1.0;

# VCS diff debounce delay in seconds
use constant VCS_DIFF_DEBOUNCE      => 0.3;
use constant VCS_DIFF_DEBOUNCE_LARGE => 1.0;  # For files > 5000 lines
use constant LARGE_FILE_THRESHOLD    => 5000;  # Lines

# How often to check if git HEAD has changed (file I/O), in seconds
use constant VCS_HEAD_CHECK_INTERVAL => 2.0;

sub new {
    my ($class, %opts) = @_;

    my $self = bless {
        buffer       => Zepto::Buffer->new($opts{text} // ''),
        path         => $opts{path},
        line_ending  => $opts{line_ending} // "\n",  # LF default
        permissions  => $opts{permissions},
        _clean_depth => 0,  # undo position at the last load/save, undef if discarded
        undo_stack   => [],
        redo_stack   => [],
        # For undo grouping
        _last_edit_time => undef,
        _undo_group     => undef,
        _undo_group_depth => 0,  # reentrancy depth for begin/end_undo_group
        # VCS integration
        _vcs_provider   => undef,
        _vcs_base       => undef,  # Cached HEAD content
        _vcs_diff       => undef,  # { added => [], modified => [], deleted => [] }
        _vcs_change_lookup   => {},  # line => 'added'|'modified'|'modified_whitespace'
        _vcs_deletion_lookup => {},  # line => 'above'|'below'
        _vcs_dirty      => 0,      # Buffer changed since last diff
        _vcs_last_diff  => 0,      # Timestamp of last diff computation
        _vcs_last_head_check => 0, # Timestamp of last HEAD change check
        _content_version => 0,     # Incremented on every content mutation
        # External file change detection
        _file_mtime     => undef,  # mtime at last load/save
    }, $class;

    # Detect VCS if path is provided (skip_vcs defers this for preview tabs)
    if (defined $opts{path} && !$opts{skip_vcs}) {
        $self->_init_vcs();
    }

    return $self;
}

# Check if a file contains binary content (NUL bytes in first 8KB)
sub _is_binary_file {
    my ($path) = @_;
    open my $fh, '<:raw', $path or return 0;
    my $sample;
    read($fh, $sample, 8192);
    close $fh;
    return 0 unless defined $sample && length($sample) > 0;
    return index($sample, "\x00") >= 0;
}

sub _format_file_size {
    my ($bytes) = @_;
    return '0 B' unless $bytes;
    if ($bytes >= 1_073_741_824) { return sprintf('%.1f GB', $bytes / 1_073_741_824); }
    if ($bytes >= 1_048_576)     { return sprintf('%.1f MB', $bytes / 1_048_576); }
    if ($bytes >= 1024)          { return sprintf('%.1f KB', $bytes / 1024); }
    return "$bytes B";
}

# Load document from file
# Options: skip_vcs => 1 to defer VCS initialization (for preview tabs)
#          max_bytes => N to read only the first N bytes (for large file preview)
sub load {
    my ($class, $path, %opts) = @_;

    # Detect binary files before attempting UTF-8 decode
    my $is_binary = _is_binary_file($path);

    if ($is_binary) {
        my $file_size = -s $path;
        my $size_str = defined $file_size ? _format_file_size($file_size) : 'unknown size';
        my $is_image = ($path =~ /\.(png|jpe?g|gif|bmp|webp|svg|ico|tiff?)$/i) ? 1 : 0;
        my $placeholder = $is_image ? "(Image file — $size_str)" : "(Binary file — $size_str)";
        my $doc = $class->new(
            text => $placeholder,
            path => $path,
            ($opts{skip_vcs} ? (skip_vcs => 1) : ()),
        );
        $doc->{_is_binary} = 1;
        $doc->{_is_image} = $is_image;
        $doc->{_truncated_preview} = 0;
        $doc->_capture_file_mtime();
        return $doc;
    }

    open my $fh, '<:encoding(UTF-8)', $path
        or die "Cannot open $path: $!";

    my ($content, $was_truncated);
    if ($opts{max_bytes}) {
        # The UTF-8 layer reads characters. Look ahead one character so a
        # file that exactly fits the limit keeps its complete last line.
        my $n = read($fh, $content, $opts{max_bytes} + 1);
        die "Cannot read $path: $!" unless defined $n;
        $was_truncated = $n > $opts{max_bytes};
        if ($was_truncated) {
            chop $content;
            my $last_nl = rindex($content, "\n");
            $content = substr($content, 0, $last_nl + 1) if $last_nl >= 0;
        }
    } else {
        local $/;
        $content = <$fh>;
    }
    close $fh;

    # Detect line ending style
    my $crlf_count = () = $content =~ /\r\n/g;
    my $lf_count = () = $content =~ /(?<!\r)\n/g;
    my $line_ending = $crlf_count > $lf_count ? "\r\n" : "\n";

    # Normalize to LF internally
    $content =~ s/\r\n/\n/g;

    # Strip trailing newline for editing (save adds it back)
    $content =~ s/\n$//;

    # Get file permissions
    my $permissions = (stat($path))[2] & 07777;

    my $doc = $class->new(
        text        => $content,
        path        => $path,
        line_ending => $line_ending,
        permissions => $permissions,
        ($opts{skip_vcs} ? (skip_vcs => 1) : ()),
    );
    $doc->{_truncated_preview} = 1 if $was_truncated;
    $doc->_capture_file_mtime();
    return $doc;
}

# Initialize VCS for a document that was loaded with skip_vcs
sub init_vcs {
    my ($self) = @_;
    return if $self->{_vcs_provider};  # already initialized
    $self->_init_vcs() if defined $self->{path};
}

# Save document to file
sub save {
    my ($self, $path) = @_;
    $path //= $self->{path};

    die "No path specified" unless defined $path;
    die "Cannot save binary file" if $self->{_is_binary};
    die "Open the full file before saving a preview\n" if $self->{_truncated_preview};

    my $content = $self->{buffer}->text();

    # Ensure file ends with newline (POSIX convention)
    if (length($content) > 0 && $content !~ /\n$/) {
        $content .= "\n";
    }

    # Convert to target line ending
    if ($self->{line_ending} eq "\r\n") {
        $content =~ s/\n/\r\n/g;
    }

    # Atomic save: write to temp file, then rename.
    # Use File::Temp for secure creation (unpredictable name, exclusive open).
    my $dir = dirname($path);
    my ($fh, $temp_path) = File::Temp::tempfile(
        '.zepto-save-XXXXXXXX',
        DIR    => $dir,
        UNLINK => 0,
    );

    eval {
        binmode($fh, ':encoding(UTF-8)');
        print $fh $content;
        close $fh or die "Cannot close temp file: $!";

        # Preserve permissions if we have them
        if (defined $self->{permissions}) {
            chmod $self->{permissions}, $temp_path;
        }

        rename $temp_path, $path
            or die "Cannot replace " . basename($path) . ": $!\n";
    };

    if ($@) {
        unlink $temp_path;  # Clean up on error
        die $@;
    }

    $self->{path} = $path;
    $self->mark_clean();
    $self->_capture_file_mtime();

    return 1;
}

# --- External file change detection ---

sub _capture_file_mtime {
    my ($self) = @_;
    return unless defined $self->{path} && -f $self->{path};
    $self->{_file_mtime} = (stat($self->{path}))[9];
}

sub check_external_changes {
    my ($self) = @_;
    return 0 unless defined $self->{path} && -f $self->{path};
    return 0 unless defined $self->{_file_mtime};

    my $current_mtime = (stat($self->{path}))[9];
    return 0 unless defined $current_mtime;

    return $current_mtime != $self->{_file_mtime};
}

sub reload_from_disk {
    my ($self) = @_;
    return unless defined $self->{path} && -f $self->{path};
    return if $self->{_is_binary};

    open my $fh, '<:encoding(UTF-8)', $self->{path}
        or die "Cannot open $self->{path}: $!";
    local $/;
    my $content = <$fh>;
    close $fh;

    # Normalize line endings
    my $crlf_count = () = $content =~ /\r\n/g;
    my $lf_count = () = $content =~ /(?<!\r)\n/g;
    $self->{line_ending} = $crlf_count > $lf_count ? "\r\n" : "\n";
    $content =~ s/\r\n/\n/g;
    $content =~ s/\n$//;

    # Replace buffer content
    $self->{buffer} = Zepto::Buffer->new($content);
    $self->{_truncated_preview} = 0;
    $self->{_content_version}++;
    $self->clear_history();
    $self->mark_clean();
    $self->_capture_file_mtime();

    # Mark VCS as needing a re-diff
    $self->{_vcs_dirty} = 1;
}

# Buffer accessors
sub buffer { $_[0]->{buffer} }
sub text { $_[0]->{buffer}->text() }
sub length { $_[0]->{buffer}->length() }
sub line_count { $_[0]->{buffer}->line_count() }
sub get_line { $_[0]->{buffer}->get_line($_[1]) }
sub get_line_content { $_[0]->{buffer}->get_line_content($_[1]) }
sub line_length { $_[0]->{buffer}->line_length($_[1]) }
sub get_text { shift->{buffer}->get_text(@_) }
sub offset_to_line_col { shift->{buffer}->offset_to_line_col(@_) }
sub line_col_to_offset { shift->{buffer}->line_col_to_offset(@_) }
sub line_start_offset { shift->{buffer}->line_start_offset(@_) }

# Document metadata
sub path { $_[0]->{path} }
sub set_path { $_[0]->{path} = $_[1] }
sub line_ending { $_[0]->{line_ending} }
sub set_line_ending { $_[0]->{line_ending} = $_[1] }
sub is_dirty {
    my ($self) = @_;
    return 1 if $self->{_undo_group} && @{$self->{_undo_group}};
    return !defined($self->{_clean_depth})
        || $self->{_clean_depth} != @{$self->{undo_stack}};
}
sub content_version { $_[0]->{_content_version} }

# Display name for UI
sub display_name {
    my ($self) = @_;
    return defined $self->{path} ? $self->{path} : '[untitled]';
}

sub filename {
    my ($self) = @_;
    return '[untitled]' unless defined $self->{path};
    my $name = $self->{path};
    $name =~ s{.*/}{};  # Strip directory
    return $name;
}

# ============================================================================
# Edit operations with undo support
# ============================================================================

# Internal: record an undo action
sub _push_undo {
    my ($self, $action) = @_;

    my $now = time();
    my $should_group = 0;

    # Branching after undo can discard the saved revision. Another edit
    # at the same stack depth must never be mistaken for that revision.
    if (defined $self->{_clean_depth} && $self->{_clean_depth} > @{$self->{undo_stack}}) {
        $self->{_clean_depth} = undef;
    }
    $self->{redo_stack} = [];
    $self->{_content_version}++;
    $self->{_vcs_dirty} = 1;

    if ($self->{_undo_group}) {
        push @{$self->{_undo_group}}, $action;
        return;
    }

    # Group consecutive single-char inserts/deletes at adjacent positions
    if (defined $self->{_last_edit_time} && @{$self->{undo_stack}}) {
        my $last = $self->{undo_stack}[-1];

        # Same operation type, within timeout, adjacent position.
        # Restricted to insert/delete: this merge heuristic reads
        # ->{text}, which only insert/delete actions have (replace
        # actions use old_text/new_text instead) -- without this guard,
        # a 'replace' action reaching here reads an undef ->{text} and
        # warns "Use of uninitialized value in numeric eq (==)".
        if ($action->{type} eq $last->{type} &&
            ($action->{type} eq 'insert' || $action->{type} eq 'delete') &&
            ($now - $self->{_last_edit_time}) < UNDO_GROUP_TIMEOUT &&
            CORE::length($action->{text}) == 1 &&
            CORE::length($last->{text}) < 100)  # Don't make groups too large
        {
            if ($action->{type} eq 'insert') {
                # Insert: new position should be at end of last insert
                if ($action->{pos} == $last->{pos} + CORE::length($last->{text})) {
                    $should_group = 1;
                    $last->{text} .= $action->{text};
                }
            }
            elsif ($action->{type} eq 'delete') {
                # Backspace: new position should be just before last delete
                if ($action->{pos} == $last->{pos} - 1) {
                    $should_group = 1;
                    $last->{text} = $action->{text} . $last->{text};
                    $last->{pos} = $action->{pos};
                }
                # Forward delete: same position
                elsif ($action->{pos} == $last->{pos}) {
                    $should_group = 1;
                    $last->{text} .= $action->{text};
                }
            }
        }
    }

    unless ($should_group) {
        push @{$self->{undo_stack}}, $action;
    }

    $self->{_last_edit_time} = $now;
}

# Insert text at position
sub insert {
    my ($self, $pos, $text) = @_;
    return if !defined($text) || $text eq '';
    return if $self->{_is_binary};

    $self->{buffer}->insert($pos, $text);

    $self->_push_undo({
        type => 'insert',
        pos  => $pos,
        text => $text,
    });

    return CORE::length($text);
}

# Delete text at position
sub delete {
    my ($self, $pos, $len) = @_;
    return '' if !defined($len) || $len <= 0;
    return '' if $self->{_is_binary};

    my $deleted = $self->{buffer}->delete($pos, $len);

    if ($deleted ne '') {
        $self->_push_undo({
            type => 'delete',
            pos  => $pos,
            text => $deleted,
        });
    }

    return $deleted;
}

# Replace text
sub replace {
    my ($self, $start, $end, $text) = @_;

    my $deleted = $self->{buffer}->delete($start, $end - $start);
    $self->{buffer}->insert($start, $text);

    # Record as a single compound action, via _push_undo() so this respects
    # an in-progress _undo_group exactly like insert()/delete() do (it used
    # to push directly onto undo_stack unconditionally, which meant a
    # replace() call made while a group was open leaked out as its own
    # standalone undo entry instead of joining the group).
    $self->_push_undo({
        type     => 'replace',
        pos      => $start,
        old_text => $deleted,
        new_text => $text,
    });

    return $deleted;
}

# Undo last action (or group of actions)
sub undo {
    my ($self) = @_;

    return 0 unless @{$self->{undo_stack}};

    my $action = pop @{$self->{undo_stack}};

    if ($action->{type} eq 'group') {
        for my $a (reverse @{$action->{actions}}) {
            $self->_apply_action($a, 'undo');
        }
    } else {
        $self->_apply_action($action, 'undo');
    }

    push @{$self->{redo_stack}}, $action;

    $self->{_content_version}++;
    $self->{_vcs_dirty} = 1;  # Mark VCS diff as stale
    $self->break_undo_group();

    return 1;
}

# Redo last undone action
sub redo {
    my ($self) = @_;

    return 0 unless @{$self->{redo_stack}};

    my $action = pop @{$self->{redo_stack}};

    if ($action->{type} eq 'group') {
        for my $a (@{$action->{actions}}) {
            $self->_apply_action($a, 'redo');
        }
    } else {
        $self->_apply_action($action, 'redo');
    }

    push @{$self->{undo_stack}}, $action;
    $self->{_content_version}++;
    $self->{_vcs_dirty} = 1;  # Mark VCS diff as stale
    $self->break_undo_group();

    return 1;
}

# Check if undo/redo is available
sub can_undo { @{$_[0]->{undo_stack}} > 0 }
sub can_redo { @{$_[0]->{redo_stack}} > 0 }

# Clear undo/redo history
sub clear_history {
    my ($self) = @_;
    $self->{_clean_depth} = $self->is_dirty() ? undef : 0;
    $self->{undo_stack} = [];
    $self->{redo_stack} = [];
    $self->{_undo_group} = [] if $self->{_undo_group};
    $self->break_undo_group();
}

# Mark document as clean (after save)
sub mark_clean {
    my ($self) = @_;
    # A save can split an explicit group without ending its caller's scope.
    $self->_flush_undo_group() if $self->{_undo_group};
    $self->{_clean_depth} = scalar @{$self->{undo_stack}};
    $self->break_undo_group();
}

# Force break undo grouping (e.g., when cursor moves)
sub break_undo_group {
    my ($self) = @_;
    $self->{_last_edit_time} = undef;
}

# begin/end_undo_group are reentrant: nested begin/end pairs (e.g. a helper
# that opens its own group while called from within an already-open outer
# group) only open the group at depth 0->1 and only close/flush it at
# depth 1->0. This makes nesting safe by construction — an inner
# begin/end pair never prematurely flushes/drops the outer group.
sub begin_undo_group {
    my ($self) = @_;
    $self->{_undo_group_depth}++;
    return if $self->{_undo_group_depth} > 1;
    $self->{_undo_group} = [];
    $self->break_undo_group();
}

sub end_undo_group {
    my ($self) = @_;
    return unless $self->{_undo_group_depth};
    $self->{_undo_group_depth}--;
    return if $self->{_undo_group_depth} > 0;

    $self->_flush_undo_group();
    $self->{_undo_group} = undef;
}

sub _flush_undo_group {
    my ($self) = @_;
    my $group = $self->{_undo_group};
    return unless @$group;
    push @{$self->{undo_stack}}, { type => 'group', actions => $group };
    $self->{_undo_group} = [];
}

sub _apply_action {
    my ($self, $action, $direction) = @_;

    if ($action->{type} eq 'insert') {
        if ($direction eq 'undo') {
            $self->{buffer}->delete($action->{pos}, CORE::length($action->{text}));
        } else {
            $self->{buffer}->insert($action->{pos}, $action->{text});
        }
    }
    elsif ($action->{type} eq 'delete') {
        if ($direction eq 'undo') {
            $self->{buffer}->insert($action->{pos}, $action->{text});
        } else {
            $self->{buffer}->delete($action->{pos}, CORE::length($action->{text}));
        }
    }
    elsif ($action->{type} eq 'replace') {
        if ($direction eq 'undo') {
            $self->{buffer}->delete($action->{pos}, CORE::length($action->{new_text}));
            $self->{buffer}->insert($action->{pos}, $action->{old_text});
        } else {
            $self->{buffer}->delete($action->{pos}, CORE::length($action->{old_text}));
            $self->{buffer}->insert($action->{pos}, $action->{new_text});
        }
    }
}

# ============================================================================
# VCS Integration
# ============================================================================

# Initialize VCS provider for this document
sub _init_vcs {
    my ($self) = @_;
    return unless defined $self->{path};

    $self->{_vcs_provider} = Zepto::VCS::Provider->detect($self->{path});

    if ($self->{_vcs_provider}) {
        # Get base content from HEAD
        $self->{_vcs_base} = $self->{_vcs_provider}->get_head_content($self->{path});
        # Compute initial diff
        $self->_compute_vcs_diff();
    }
}

# Check if VCS is available for this document
sub has_vcs {
    my ($self) = @_;
    return defined $self->{_vcs_provider};
}

# Get VCS provider name (e.g., "git")
sub vcs_name {
    my ($self) = @_;
    return $self->{_vcs_provider} ? $self->{_vcs_provider}->name : undef;
}

# Mark VCS diff as needing recomputation
sub _mark_vcs_dirty {
    my ($self) = @_;
    $self->{_vcs_dirty} = 1;
}

# Compute VCS diff (call after edits, debounced)
sub _compute_vcs_diff {
    my ($self) = @_;
    return unless $self->{_vcs_provider};

    # No base content means file is untracked/new — no diff markers to show
    if (!defined $self->{_vcs_base} || $self->{_vcs_base} eq '') {
        $self->{_vcs_diff} = undef;
        $self->{_vcs_dirty} = 0;
        $self->{_vcs_last_diff} = time();
        $self->_rebuild_vcs_lookup();
        return;
    }

    my $current_text = $self->{buffer}->text();
    $self->{_vcs_diff} = Zepto::Diff->diff($self->{_vcs_base}, $current_text);
    $self->{_vcs_dirty} = 0;
    $self->{_vcs_last_diff} = time();

    # Rebuild O(1) lookup hashes (used by vcs_change_status/vcs_deletion_status)
    $self->_rebuild_vcs_lookup();
}

# Update VCS diff if needed (debounced)
# Call this periodically (e.g., on idle or before render)
sub update_vcs_diff {
    my ($self, $perf) = @_;
    return unless $self->{_vcs_provider};

    # Check if HEAD changed (e.g., commit in another window)
    # Debounced — head_changed() does file I/O on every call
    my $now = time();
    if ($now - $self->{_vcs_last_head_check} >= VCS_HEAD_CHECK_INTERVAL) {
        $self->{_vcs_last_head_check} = $now;
        $perf->{vcs_head_check} = 1 if $perf;
        if ($self->{_vcs_provider}->head_changed()) {
            $self->{_vcs_provider}->invalidate_cache($self->{path});
            $self->{_vcs_base} = $self->{_vcs_provider}->get_head_content($self->{path});
            $self->{_vcs_base_lines} = undef;
            $self->{_vcs_dirty} = 1;  # Force recompute
        }
    }

    return unless $self->{_vcs_dirty};

    $now = time();
    my $debounce = $self->line_count() > LARGE_FILE_THRESHOLD
        ? VCS_DIFF_DEBOUNCE_LARGE : VCS_DIFF_DEBOUNCE;
    if ($now - $self->{_vcs_last_diff} >= $debounce) {
        $self->_compute_vcs_diff();
        $perf->{vcs_diff} = 1 if $perf;
    }
}

# Force immediate VCS diff recomputation
sub refresh_vcs_diff {
    my ($self) = @_;
    return unless $self->{_vcs_provider};
    $self->_compute_vcs_diff();
}

# Rebuild O(1) VCS lookup hashes from diff arrays.
# Called once per diff recomputation, not per frame.
sub _rebuild_vcs_lookup {
    my ($self) = @_;
    my %change;
    my %deletion;

    if ($self->{_vcs_diff}) {
        my $diff = $self->{_vcs_diff};
        for my $l (@{$diff->{added}})    { $change{$l} = 'added'; }
        for my $l (@{$diff->{modified}}) { $change{$l} //= 'modified'; }
        for my $l (@{$diff->{modified_whitespace} // []}) { $change{$l} //= 'modified_whitespace'; }
        for my $l (@{$diff->{deleted}})  {
            $deletion{$l} = 'below';
            $deletion{$l + 1} = 'above' if !exists $deletion{$l + 1};
        }
    }

    $self->{_vcs_change_lookup}   = \%change;
    $self->{_vcs_deletion_lookup} = \%deletion;
}

# Get VCS deletion status for a specific line (0-indexed)
# Returns: 'above', 'below', or undef
# Used for column 1 of the two-column VCS gutter
sub vcs_deletion_status {
    my ($self, $line) = @_;
    return $self->{_vcs_deletion_lookup}{$line};
}

# Get VCS change status for a specific line (0-indexed)
# Returns: 'added', 'modified', 'modified_whitespace', or undef
sub vcs_change_status {
    my ($self, $line) = @_;
    return $self->{_vcs_change_lookup}{$line};
}

# Legacy wrapper for compatibility - returns first applicable status
sub vcs_line_status {
    my ($self, $line) = @_;
    return $self->vcs_deletion_status($line) ? 'deleted_' . $self->vcs_deletion_status($line)
         : $self->vcs_change_status($line);
}

# Get full VCS diff data (for advanced use)
sub vcs_diff {
    my ($self) = @_;
    return $self->{_vcs_diff};
}

# Invalidate VCS cache (call after save to refresh base content)
sub invalidate_vcs_cache {
    my ($self) = @_;
    return unless $self->{_vcs_provider};

    $self->{_vcs_provider}->invalidate_cache($self->{path});
    $self->{_vcs_base} = $self->{_vcs_provider}->get_head_content($self->{path});
    $self->{_vcs_base_lines} = undef;
    $self->_compute_vcs_diff();
}

# Get base (HEAD) text split into lines (cached)
sub vcs_base_lines {
    my ($self) = @_;
    return [] unless defined $self->{_vcs_base};
    $self->{_vcs_base_lines} //= [split(/\n/, $self->{_vcs_base}, -1)];
    return $self->{_vcs_base_lines};
}

# Get enriched hunk data from the diff result
sub vcs_hunks {
    my ($self) = @_;
    return $self->{_vcs_diff} ? ($self->{_vcs_diff}{hunks} // []) : [];
}

# Find the hunk index for a given document line (0-indexed)
# Returns the hunk index if the line has a VCS marker, undef otherwise
sub vcs_hunk_at_line {
    my ($self, $doc_line) = @_;
    my $hunks = $self->vcs_hunks();

    for my $i (0 .. $#$hunks) {
        my $h = $hunks->[$i];

        # Check if doc_line is in this hunk's current_lines
        for my $cl (@{$h->{current_lines}}) {
            return $i if $cl == $doc_line;
        }

        # For deletion hunks, check the marker position
        if ($h->{type} eq 'deleted') {
            my $marker;
            if ($h->{prev_curr_line} == -1) {
                $marker = 0;
            } elsif (!defined $h->{next_curr_line}) {
                $marker = $self->line_count() > 0 ? $self->line_count() - 1 : 0;
            } else {
                $marker = $h->{prev_curr_line};
            }
            return $i if $marker == $doc_line || ($marker + 1) == $doc_line;
        }
    }

    return undef;
}

1;
