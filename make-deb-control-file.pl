#!/usr/bin/env perl
use strict;
use warnings;
use feature 'signatures';
use File::Slurp qw(read_file);
use Path::Tiny;

# -------------------------------------------------------------------------
# User Configuration
# -------------------------------------------------------------------------
my $description_postfix = ' (repackaged from Gentoo Portage)';
my $debian_version      = '9999-1';
my $architecture        = 'amd64';
my $maintainer          = 'anon <anon@localhost>';

# -------------------------------------------------------------------------
# Main Logic
# -------------------------------------------------------------------------
sub generate_control ($target_path_raw) {
    die "Usage: $0 <package-path> (e.g. ./app-text/tree/)\n" unless defined $target_path_raw;

    my $package_dir = path($target_path_raw);
    die "Target directory does not exist: $package_dir\n" unless $package_dir->is_dir;

    # Normalize package name from path argument:
    # 1. Strip leading relative dots and slashes
    # 2. Strip trailing slashes
    # 3. Substitute internal slashes with hyphens
    my $clean_path = $target_path_raw;
    $clean_path =~ s{^\./}{};
    $clean_path =~ s{^/+}{};
    $clean_path =~ s{/+$}{};
    
    my $package_name = $clean_path;
    $package_name =~ s{/}{-}g;
    $package_name = lc($package_name);

    # Locate DESCRIPTION within Portage's VDB: var/db/pkg/*/*/DESCRIPTION
    my $vdb_dir = $package_dir->child('var', 'db', 'pkg');
    die "Portage VDB directory not found: $vdb_dir\n" unless $vdb_dir->is_dir;

    my $desc_file;
    my $iter = $vdb_dir->iterator({ recurse => 1 });
    while (my $file = $iter->()) {
        if ($file->is_file && $file->basename eq 'DESCRIPTION') {
            $desc_file = $file;
            last;
        }
    }

    die "Could not find a valid DESCRIPTION file inside $vdb_dir\n" unless defined $desc_file;

    # Slurp description and construct full text
    my $desc_content = read_file($desc_file->stringify);
    chomp($desc_content);
    my $final_description = $desc_content . $description_postfix;

    # Assemble control content without heredocs
    my @control_lines = (
        "Package: "      . $package_name,
        "Version: "      . $debian_version,
        "Architecture: " . $architecture,
        "Maintainer: "   . $maintainer,
        "Description: "  . $final_description,
    );

    # Stream resulting specification directly to STDERR as requested
    print STDERR join("\n", @control_lines), "\n";
}

generate_control($ARGV[0]);
