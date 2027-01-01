# Recipes

A `.land/setup.sh` and a `.land/tests` to start from, one file per recipe. When a repository has no `.land/tests` and
no CI workflow, land uses the recipe that fits it. To change one, copy both files into your repository, try them with
`land check` and commit them. The committed files are what land checks from then on, and a later catalog never changes
them. The list with every recipe is at https://useland.dev/docs/recipes.

## Adding a recipe

Open a pull request at https://github.com/Ataraxy-Labs/land-sdk that adds one file, `recipes/<name>.md`. Before
sending it, run the recipe on a real repository with `land add` until it is accepted, and say which repository in the
pull request. Once it is in land, it is used for every repository it fits.

## The file

```
# <name>                      the file's name without .md: letters, digits and -

A sentence or two on what it installs and how it splits the tests.

when: <file> <file>           every one of these is at the repository's root; a|b is either
group: <group>                at most one recipe of a group is offered: the one whose when names the most files

## setup.sh
(a fenced block: the whole .land/setup.sh)

## tests [<variant>] [if <file> has <text>]
(a fenced block: the whole .land/tests)
```

A recipe may have several `## tests` sections. The first one whose condition holds and whose every pattern matches a
file of the repository is offered, named `<name>-<variant>` (or `<name>` with no variant); with none, the recipe is
not offered. So a last section with no pattern (`-` in the files column) is the fallback. `group` defaults to the
name.

Rules a recipe follows, because the check does: setup.sh runs as root with the network on and installs everything
system-wide (`/usr/local`, `/opt`); the tests run offline, as an unprivileged user, with a fresh HOME. Pin the versions
you install. The format of `.land/tests` is at https://useland.dev/docs/tests-file.
