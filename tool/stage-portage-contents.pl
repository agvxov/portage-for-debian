#!/usr/bin/env perl
use strict;
use warnings;
use feature 'signatures';
use File::Slurp qw(read_file);
use Path::Tiny;

sub usage () {
    print "Usage: stage-portage-contents.pl <portage-root-dir> <clean-stage-dir>\n";
    print "\nMaterialize a clean package payload tree strictly from Portage VDB CONTENTS.\n";
    print "\nOptions:\n";
    print "  -h, --help    Show this help message and exit\n";
}

sub resolve_target_identity ($source_root_raw) {
    my $source_root = path($source_root_raw);
    die "Portage root directory does not exist: $source_root\n" unless $source_root->is_dir;

    my $clean_path = $source_root_raw;
    $clean_path =~ s{^\./}{};
    $clean_path =~ s{^/+}{};
    $clean_path =~ s{/+$}{};

    my @path_components = grep { length } split m{/+}, $clean_path;
    my $package_name = pop @path_components;
    my $package_category = pop @path_components;
    die "Portage root path must end in <category>/<package>: $source_root_raw\n"
        unless defined $package_name && defined $package_category;

    return {
        source_root => $source_root,
        category    => $package_category,
        name        => $package_name,
    };
}

sub read_trimmed_field ($package_entry, $field_name) {
    my $field_file = $package_entry->child($field_name);
    return undef unless $field_file->is_file;

    my $field_value = read_file($field_file->stringify);
    $field_value =~ s/\s+\z//;
    return $field_value;
}

sub locate_vdb_entry ($target_identity) {
    my $vdb_category_dir = $target_identity->{source_root}->child(
        'var', 'db', 'pkg', $target_identity->{category}
    );
    die "Portage VDB category directory not found: $vdb_category_dir\n"
        unless $vdb_category_dir->is_dir;

    my @matching_entries;
    my $entry_iterator = $vdb_category_dir->iterator;
    while (my $candidate_entry = $entry_iterator->()) {
        next unless $candidate_entry->is_dir;

        my $recorded_category = read_trimmed_field($candidate_entry, 'CATEGORY');
        my $recorded_pf = read_trimmed_field($candidate_entry, 'PF');
        next unless defined $recorded_category && defined $recorded_pf;
        next unless $recorded_category eq $target_identity->{category};
        next unless $recorded_pf =~ /^\Q$target_identity->{name}\E-(.+)$/;

        push @matching_entries, $candidate_entry;
    }

    die "Package $target_identity->{category}/$target_identity->{name} not found in VDB\n"
        unless @matching_entries;
    die "Multiple VDB entries found for $target_identity->{category}/$target_identity->{name}\n"
        unless @matching_entries == 1;

    return $matching_entries[0];
}

sub normalize_recorded_relative_path ($recorded_path, $recorded_eprefix) {
    my $normalized_path = $recorded_path;
    if (defined $recorded_eprefix && length $recorded_eprefix) {
        my $clean_eprefix = $recorded_eprefix;
        $clean_eprefix =~ s{/+$}{};
        if (length $clean_eprefix && $normalized_path =~ m{^\Q$clean_eprefix\E(/.*)?$}) {
            $normalized_path = defined $1 ? $1 : '/';
        }
    }

    $normalized_path =~ s{^/+}{};
    die "Empty path entry in Portage CONTENTS: $recorded_path\n"
        unless length $normalized_path;

    for my $segment (split m{/+}, $normalized_path) {
        die "Unsafe relative segment in Portage CONTENTS path: $recorded_path\n"
            if $segment eq '..';
    }

    return $normalized_path;
}

sub stage_package_contents ($source_root_raw, $clean_stage_raw) {
    my $target_identity = resolve_target_identity($source_root_raw);
    my $vdb_entry = locate_vdb_entry($target_identity);
    my $contents_file = $vdb_entry->child('CONTENTS');
    die "Portage VDB CONTENTS file not found: $contents_file\n"
        unless $contents_file->is_file;

    my $recorded_eprefix = read_trimmed_field($vdb_entry, 'EPREFIX');
    my $source_root = $target_identity->{source_root};
    my $clean_stage_dir = path($clean_stage_raw);
    $clean_stage_dir->mkpath;
    chmod(0755, $clean_stage_dir->stringify)
        or die "Failed to set permissions on staging root $clean_stage_dir: $!\n";

    my @contents_lines = read_file($contents_file->stringify, chomp => 1);
    for my $contents_line (@contents_lines) {
        next unless length $contents_line;

        if ($contents_line =~ /^dir (.+)$/) {
            my $relative_path = normalize_recorded_relative_path($1, $recorded_eprefix);
            my $source_dir = $source_root->child($relative_path);
            my $dest_dir = $clean_stage_dir->child($relative_path);
            $dest_dir->mkpath;
            if ($source_dir->exists) {
                my $source_mode = (lstat($source_dir->stringify))[2];
                chmod($source_mode & 07777, $dest_dir->stringify)
                    or die "Failed to set permissions on directory $dest_dir: $!\n";
            }
        } elsif ($contents_line =~ /^obj (.+) ([0-9a-f]{32}) ([0-9]+)$/) {
            my ($raw_path, $mtime_epoch) = ($1, $3);
            my $relative_path = normalize_recorded_relative_path($raw_path, $recorded_eprefix);
            my $source_file = $source_root->child($relative_path);
            my $dest_file = $clean_stage_dir->child($relative_path);
            die "Recorded object missing from staging root: $source_file\n"
                unless -f $source_file->stringify;

            $dest_file->parent->mkpath;
            unlink($dest_file->stringify) if -e $dest_file->stringify || -l $dest_file->stringify;
            if (!link($source_file->stringify, $dest_file->stringify)) {
                $source_file->copy($dest_file);
                my $source_mode = (stat($source_file->stringify))[2];
                chmod($source_mode & 07777, $dest_file->stringify)
                    or die "Failed to set permissions on file $dest_file: $!\n";
                utime($mtime_epoch, $mtime_epoch, $dest_file->stringify);
            }
        } elsif ($contents_line =~ /^sym (.+) -> (.+) ([0-9]+)$/) {
            my ($raw_path, $symlink_target) = ($1, $2);
            my $relative_path = normalize_recorded_relative_path($raw_path, $recorded_eprefix);
            my $dest_link = $clean_stage_dir->child($relative_path);
            $dest_link->parent->mkpath;
            unlink($dest_link->stringify) if -e $dest_link->stringify || -l $dest_link->stringify;
            symlink($symlink_target, $dest_link->stringify)
                or die "Failed to create symlink $dest_link -> $symlink_target: $!\n";
        } else {
            die "Unsupported Portage CONTENTS record: $contents_line\n";
        }
    }
}

sub main (@cli_args) {
    for my $arg (@cli_args) {
        if ($arg eq '-h' || $arg eq '--help') {
            usage();
            exit 0;
        }
    }

    if (@cli_args != 2) {
        usage();
        exit 1;
    }

    stage_package_contents($cli_args[0], $cli_args[1]);
}

main(@ARGV);
