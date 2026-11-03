#!/usr/bin/env perl
use strict;
use warnings;
use feature 'signatures';
use Path::Tiny;

sub setup_gnu_shims ($target_dir_raw) {
    # -- CLI
    die "Usage: $0 <destination_directory>\n" unless defined $target_dir_raw;

    my $dest_dir = path($target_dir_raw)->absolute;
    die "Destination directory does not exist or is not a directory: $dest_dir\n"
        unless $dest_dir->is_dir;

    # -- Core
    # Map of foreign tool expectations to canonical host binary names
    my %tools = (
        gtar      => 'tar',
        gmake     => 'make',
        gsed      => 'sed',
        gawk      => 'awk',
        gpatch    => 'patch',
        gfind     => 'find',
        gxargs    => 'xargs',
        gm4       => 'm4',
        ggrep     => 'grep',
        gdate     => 'date',
        ginstall  => 'install',
        greadlink => 'readlink',
    );

    # Helper to resolve binary on host PATH,
    #  excluding destination dir to avoid cycles
    my $resolve_binary = sub ($binary) {
        for my $dir (split /:/, $ENV{PATH} // '') {
            next unless length $dir;
            my $candidate = path($dir)->child($binary);
            next if $candidate->parent->absolute eq $dest_dir;
            return $candidate if $candidate->is_file && -x $candidate;
        }
        return undef;
    };

    for my $alias (sort keys %tools) {
        my $target_binary = $tools{$alias};
        my $link_path     = $dest_dir->child($alias);

        if ($link_path->exists || -l $link_path) {
            warn "[SKIP] $alias already exists in $dest_dir\n";
            next;
        }

        my $host_path = $resolve_binary->($target_binary);
        if (!$host_path) {
            warn "[WARN] Host tool '$target_binary' not found in PATH; skipping '$alias'\n";
            next;
        }

        # Consecrate symlink
        if (symlink($host_path->stringify, $link_path->stringify)) {
            print "[LINK] $alias -> $host_path\n";
        } else {
            warn "[FAIL] Unable to link $alias to $host_path: $!\n";
        }
    }
}

setup_gnu_shims($ARGV[0]);
