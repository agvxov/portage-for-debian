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
