# Portage for Debian Troubleshooting

## Server side 

### 3. Routine Admin Workflow

#### Portage throws Bash errors

Portage updates Bash quite quickly,
while your server may have a meaningfully older version.

You should update your Bash if you can, that solves it.
If you don't, you will also likely have trouble with newer ebuilds,
which will be skipped with an error, gracefully.

The following snippet *attempts* to search for the newest Portage that is likely to work,
and if found, pins it.
Be warned, this snippet is not all that reliable,
but principle still follows.

```bash
repo=portage/source

git -C "$repo" fetch --depth 1 --tags origin
pick=
for ref in $(git -C "$repo" for-each-ref --sort=-creatordate --format='%(refname:short)' refs/tags); do
    git -C "$repo" cat-file -e "$ref:bin/isolated-functions.sh" 2>/dev/null || continue
    ok=1
    for f in $(git -C "$repo" ls-tree --name-only "$ref" bin/); do
        case $f in
            *.sh) git -C "$repo" show "$ref:$f" | bash -n 2>/dev/null || { ok=0; break; } ;;
        esac
    done
    if [ "$ok" -eq 1 ]; then pick=$ref; break; fi
done

[ -n "$pick" ] || { echo "no compatible tag found" >&2; exit 1; }

git -C "$repo" checkout "$pick"
git -C "$repo" describe --tags
```

---

#### EAPI errors

As mentioned Portage takes advantage of new Bash features
and *some* of that is encoded in the EAPI version.

You either accept that bleeding edge ebuilds won't process at all,
or you get yourself a newer Bash.

Bash is by and large backwards compatible and nothing is linking to it,
therefor it is safe and the easiest to replace the system installation
with a newer version.

---

#### GCC old

Take my example, I tried compiling C23 code on Debian Trixie,
which came with GCC 14 that only had partial support,
but namely lacked `#embed`,
preventing me from building.

Theoretically, as long as you configure `-static-libgcc` in `make.conf`,
you could work with a newer compiler on the old system.
However replacing your system compiler is an infinite pain hole
and the project currently has no support for chrooting.
You *could* try just injecting the bloody thing in path,
and or configuring `$CC`,
but an ebuild is technically speaking free to do whatever the fuck it pleases.

For my example, updating the system and throwing away some potential compatibility was easier
than figuring it out and putting the compiler in the bag.

---
