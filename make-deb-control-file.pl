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
# Main Logic
# -------------------------------------------------------------------------
sub target_package_info ($target_path_raw) {
    die "Usage: $0 <package-path> (e.g. ./app-text/tree/)\n" unless defined $target_path_raw;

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
        category => $target_category,
        name => $target_name,
        package_name => lc("$target_category-$target_name"),
    };
}

sub read_package_field ($package_entry, $field) {
    my $field_file = $package_entry->child($field);
    return unless $field_file->is_file;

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

sub read_package_metadata ($vdb_package, $target) {
    my $package_entry = $vdb_package->{entry};
    my $description = read_package_field($package_entry, 'DESCRIPTION');
    die "DESCRIPTION not found for $target->{category}/$target->{name}\n"
        unless defined $description;

    my $chost = read_package_field($package_entry, 'CHOST');
    die "CHOST not found for $target->{category}/$target->{name}\n" unless defined $chost;

    my $compiler = read_package_field($package_entry, 'CC') // 'unknown';
    my $cflags = read_package_field($package_entry, 'CFLAGS') // 'unknown';
    my $useflags = read_package_field($package_entry, 'USE') // 'unknown';

    my @dependencies;
    for my $field (qw(DEPEND RDEPEND BDEPEND PDEPEND IDEPEND)) {
        my $dependency = read_package_field($package_entry, $field);
        push @dependencies, "$field=$dependency" if defined $dependency && length $dependency;
    }

    my $description_postfix = " (repackaged from Gentoo Portage; compiler: $compiler; CFLAGS: $cflags; USE: $useflags)";
    return {
        version => $vdb_package->{version} . '-1',
        architecture => debian_architecture($chost),
        description => $description . $description_postfix,
        dependencies => \@dependencies,
    };
}

sub generate_control ($target_path_raw) {
    my $target = target_package_info($target_path_raw);
    my $vdb_package = find_vdb_package($target);
    my $metadata = read_package_metadata($vdb_package, $target);

    my @control_lines = (
        "Package: "      . $target->{package_name},
        "Version: "      . $metadata->{version},
        "Architecture: " . $metadata->{architecture},
        "Maintainer: "   . $maintainer,
        "Description: "  . $metadata->{description},
    );

    print STDERR join("\n", @control_lines), "\n";
}

generate_control($ARGV[0]);
