#!/usr/bin/env perl
use strict;
use warnings;
use feature 'signatures';
use File::Slurp qw(read_file);
use Path::Tiny;

# -------------------------------------------------------------------------
# User Configuration
# -------------------------------------------------------------------------
my $maintainer = 'anon <anon@localhost>';

# -------------------------------------------------------------------------
# CLI & Metadata Normalization
# -------------------------------------------------------------------------
sub usage () {
    print "Usage: make-deb-control-file.pl [--iteration <n>] <package-path>\n";
    print "\nExtract Portage VDB metadata and emit Debian control fields.\n";
    print "\nArguments:\n";
    print "  <package-path>      Staging directory ending in <category>/<package>\n";
    print "\nOptions:\n";
    print "  --iteration <n>     Build iteration integer >= 1 (default: 1)\n";
    print "  -h, --help          Show this help message and exit\n";
}

sub normalize_debian_package_name ($category, $name, $raw_slot) {
    my $base_name = lc("$category-$name");
    $base_name =~ s/[^a-z0-9+.-]/-/g;
    $base_name =~ s/^-+/pkg-/;

    my $main_slot = defined $raw_slot ? $raw_slot : '0';
    $main_slot =~ s{/.*$}{};
    $main_slot =~ s/^\s+|\s+$//g;

    if (length $main_slot && $main_slot ne '0') {
        my $sanitized_slot = lc($main_slot);
        $sanitized_slot =~ s/[^a-z0-9+.-]/-/g;
        $sanitized_slot =~ s/^-+|-+$//g;
        $base_name .= "-slot-$sanitized_slot" if length $sanitized_slot;
    }

    return $base_name;
}

sub normalize_debian_version ($gentoo_pvr, $iteration) {
    my $upstream_pv = $gentoo_pvr;
    my $gentoo_pr = 0;

    if ($upstream_pv =~ s/-r([0-9]+)\z//) {
        $gentoo_pr = int($1);
    }

    $upstream_pv =~ s/_(alpha|beta|pre|rc)([0-9]*)/~$1$2/g;
    $upstream_pv =~ s/_p([0-9]*)/+p$1/g;
    $upstream_pv =~ s/_/./g;

    return "${upstream_pv}-r${gentoo_pr}.${iteration}";
}

sub extract_primary_homepage ($raw_homepage) {
    return undef unless defined $raw_homepage && length $raw_homepage;

    for my $token (split /\s+/, $raw_homepage) {
        return $token if $token =~ m{^https?://\S+$};
    }
    return undef;
}

sub target_package_info ($target_path_raw) {
    die "Usage: $0 [--iteration <n>] <package-path>\n" unless defined $target_path_raw;

    my $package_dir = path($target_path_raw);
    die "Target directory does not exist: $package_dir\n" unless $package_dir->is_dir;

    my $clean_path = $target_path_raw;
    $clean_path =~ s{^\./}{};
    $clean_path =~ s{^/+}{};
    $clean_path =~ s{/+$}{};

    my @path_components = grep { length } split m{/+}, $clean_path;
    my $target_name = pop @path_components;
    my $target_category = pop @path_components;
    die "Package path must end in <category>/<package>: $target_path_raw\n"
        unless defined $target_name && defined $target_category;

    return {
        directory => $package_dir,
        category  => $target_category,
        name      => $target_name,
    };
}

sub read_package_field ($package_entry, $field) {
    my $field_file = $package_entry->child($field);
    return undef unless $field_file->is_file;

    my $value = read_file($field_file->stringify);
    $value =~ s/\s+\z//;
    return $value;
}

sub find_vdb_package ($target) {
    my $vdb_dir = $target->{directory}->child('var', 'db', 'pkg');
    die "Portage VDB directory not found: $vdb_dir\n" unless $vdb_dir->is_dir;

    my $category_dir = $vdb_dir->child($target->{category});
    die "Package category not found in Portage VDB: $target->{category}\n"
        unless $category_dir->is_dir;

    my @package_entries;
    my $entry_iter = $category_dir->iterator;
    while (my $entry = $entry_iter->()) {
        next unless $entry->is_dir;

        my $category = read_package_field($entry, 'CATEGORY');
        my $pf = read_package_field($entry, 'PF');
        next unless defined $category && defined $pf;
        next unless $category eq $target->{category};

        my ($version) = $pf =~ /^\Q$target->{name}\E-(.+)$/;
        next unless defined $version;

        push @package_entries, { entry => $entry, version => $version };
    }

    die "Could not find $target->{category}/$target->{name} in Portage VDB\n"
        unless @package_entries;
    die "Multiple installed versions found for $target->{category}/$target->{name}\n"
        unless @package_entries == 1;

    return $package_entries[0];
}

sub debian_architecture ($chost) {
    my $architecture_triplet = $chost;
    $architecture_triplet =~ s/^([^-]+)-pc-(.+)$/$1-$2/;
    open my $architecture_pipe, '-|', 'dpkg-architecture', "-t$architecture_triplet", '-qDEB_HOST_ARCH'
        or die "Could not run dpkg-architecture: $!\n";
    my $architecture = <$architecture_pipe>;
    close $architecture_pipe
        or die "Could not derive Debian architecture from CHOST '$chost'\n";
    chomp $architecture if defined $architecture;
    die "dpkg-architecture returned no architecture for CHOST '$chost'\n"
        unless defined $architecture && length $architecture;

    return $architecture;
}

sub read_package_metadata ($vdb_package, $target, $iteration) {
    my $package_entry = $vdb_package->{entry};
    my $description = read_package_field($package_entry, 'DESCRIPTION');
    die "DESCRIPTION not found for $target->{category}/$target->{name}\n"
        unless defined $description;
    $description =~ s/\s+/ /g;
    $description =~ s/^\s+|\s+$//g;

    my $chost = read_package_field($package_entry, 'CHOST');
    die "CHOST not found for $target->{category}/$target->{name}\n" unless defined $chost;

    my $slot = read_package_field($package_entry, 'SLOT') // '0';
    my $license = read_package_field($package_entry, 'LICENSE');
    my $homepage = extract_primary_homepage(read_package_field($package_entry, 'HOMEPAGE'));
    my $compiler = read_package_field($package_entry, 'CC') // 'unknown';
    my $cflags = read_package_field($package_entry, 'CFLAGS') // 'unknown';
    my $useflags = read_package_field($package_entry, 'USE') // 'unknown';
    for my $meta_val ($compiler, $cflags, $useflags) {
        $meta_val =~ s/\s+/ /g;
        $meta_val =~ s/^\s+|\s+$//g;
    }
    if (defined $license) {
        $license =~ s/\s+/ /g;
        $license =~ s/^\s+|\s+$//g;
    }

    my @dependencies;
    for my $field (qw(DEPEND RDEPEND BDEPEND PDEPEND IDEPEND)) {
        my $dependency = read_package_field($package_entry, $field);
        push @dependencies, "$field=$dependency" if defined $dependency && length $dependency;
    }

    my $description_postfix = " (repackaged from Gentoo Portage; compiler: $compiler; CFLAGS: $cflags; USE: $useflags)";
    return {
        package_name => normalize_debian_package_name($target->{category}, $target->{name}, $slot),
        version      => normalize_debian_version($vdb_package->{version}, $iteration),
        architecture => debian_architecture($chost),
        license      => $license,
        homepage     => $homepage,
        description  => $description . $description_postfix,
        dependencies => \@dependencies,
    };
}

sub generate_control ($target_path_raw, $iteration) {
    my $target = target_package_info($target_path_raw);
    my $vdb_package = find_vdb_package($target);
    my $metadata = read_package_metadata($vdb_package, $target, $iteration);

    my @control_lines = (
        "Package: "      . $metadata->{package_name},
        "Version: "      . $metadata->{version},
        "Architecture: " . $metadata->{architecture},
        "Maintainer: "   . $maintainer,
    );
    if (defined $metadata->{license} && length $metadata->{license}) {
        push @control_lines, "License: " . $metadata->{license};
    }
    if (defined $metadata->{homepage}) {
        push @control_lines, "Homepage: " . $metadata->{homepage};
    }
    push @control_lines, "Description: " . $metadata->{description};

    print join("\n", @control_lines), "\n";
}

sub main (@cli_args) {
    my $iteration = 1;
    my $target_path_raw;

    while (@cli_args) {
        my $arg = shift @cli_args;
        if ($arg eq '-h' || $arg eq '--help') {
            usage();
            exit 0;
        } elsif ($arg eq '--iteration') {
            my $iter_raw = shift @cli_args;
            if (!defined $iter_raw || $iter_raw !~ /^[1-9][0-9]*$/) {
                warn "Invalid --iteration value (must be integer >= 1)\n";
                usage();
                exit 1;
            }
            $iteration = int($iter_raw);
        } elsif ($arg =~ /^--iteration=(.+)$/) {
            my $iter_raw = $1;
            if ($iter_raw !~ /^[1-9][0-9]*$/) {
                warn "Invalid --iteration value (must be integer >= 1)\n";
                usage();
                exit 1;
            }
            $iteration = int($iter_raw);
        } elsif ($arg eq '--') {
            if (@cli_args == 1 && !defined $target_path_raw) {
                $target_path_raw = shift @cli_args;
            } else {
                usage();
                exit 1;
            }
        } elsif ($arg =~ /^-/) {
            warn "Unknown option: $arg\n";
            usage();
            exit 1;
        } elsif (!defined $target_path_raw) {
            $target_path_raw = $arg;
        } else {
            usage();
            exit 1;
        }
    }

    if (!defined $target_path_raw) {
        usage();
        exit 1;
    }

    generate_control($target_path_raw, $iteration);
}

main(@ARGV);
