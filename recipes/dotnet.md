# dotnet

The .NET SDK that `global.json` asks for, or the newest one the projects need, with every runtime they target. Packages are
downloaded once, from the project files alone, so an edit of a source does not run setup again. The solution is built once
and each test project is a unit that runs on what was built. .NET writes the commit into every assembly and NuGet writes
your home folder into its lists, and either would make each push change every project: the build leaves out the first and
fixes the second, so a test project runs again only when something it loads changed. The `dotnet` that setup puts on the
path sends no usage data and looks for no updates, for a test that reaches the network runs every time. With `Microsoft.Testing.Platform` in
`global.json`, write `dotnet test --project {file}`.

when: *.sln|*.slnx|*.csproj|*.fsproj|*.vbproj

## setup.sh

```sh
#!/bin/sh
set -e
apt-get update -qq && apt-get install -y -qq --no-install-recommends curl ca-certificates git tzdata '^libicu[0-9]+$'
export HOME=/root NUGET_PACKAGES=/opt/nuget DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 MSBUILDDISABLENODEREUSE=1 EnableWindowsTargeting=true NuGetAudit=false RequiresAspNetWebAssets=true
# .NET refuses a named lock to a user with no home, and the tests' user has none
sed -i 's#^\(nobody:.*\):/nonexistent:#\1:/tmp:#' /etc/passwd
mkdir -p /opt/nuget /tmp/projects
projects() { find . \( -name .git -o -name bin -o -name obj -o -name node_modules \) -prune -o -type f \( -name '*.sln' -o -name '*.slnx' -o -name '*.??proj' -o -name '*.props' -o -name '*.targets' -o -name '*.nupkg' -o -iname nuget.config -o -name packages.lock.json -o -name global.json \) -print0; }
projects | xargs -0 cp --parents -t /tmp/projects
cd /tmp/projects
curl -fsSL https://dot.net/v1/dotnet-install.sh -o /tmp/dotnet-install.sh
get() { bash /tmp/dotnet-install.sh --install-dir /usr/share/dotnet --no-path "$@" >/dev/null; }
targets=$(find . -type f \( -name '*.??proj' -o -name '*.props' -o -name '*.targets' \) -exec grep -hoE '[>;] *net(coreapp)?[0-9]+\.[0-9]+' {} + | grep -oE '[0-9]+\.[0-9]+' | sort -Vu)
asked=$(find . -maxdepth 2 -name global.json | sort | head -1 | xargs -r cat | tr -d ' \t\r\n' | sed -n 's/.*"sdk":{[^}]*"version":"\([^"]*\)".*/\1/p')
if [ -n "$asked" ]; then get --version "$asked" || get --channel "$(echo "$asked" | cut -d. -f1,2)"; else get --channel "$(printf '%s\n' 10.0 $targets | sort -V | tail -1)"; fi
for version in $targets; do get --channel "$version" --runtime aspnetcore || echo "no .NET $version to install" >&2; done
PATH=/usr/share/dotnet:$PATH
all() { find . -maxdepth 2 "$@" -exec sh -c 'dotnet restore "$1" && touch /tmp/restored' _ {} \; ; }
all \( -name '*.sln' -o -name '*.slnx' \)
[ -f /tmp/restored ] || all -name '*.??proj'
rm /tmp/restored
rm -rf /tmp/projects /tmp/dotnet-install.sh
chmod -R a+rwX /opt/nuget
cat > /usr/local/bin/dotnet <<'EOF'
#!/bin/sh
export DOTNET_CLI_TELEMETRY_OPTOUT=1 TESTINGPLATFORM_TELEMETRY_OPTOUT=1 DOTNET_CLI_WORKLOAD_UPDATE_NOTIFY_DISABLE=true DOTNET_SDK_VULNERABILITY_CHECK_DISABLE=true DOTNET_NOLOGO=1 NUGET_PACKAGES=/opt/nuget
exec /usr/share/dotnet/dotnet "$@"
EOF
chmod 755 /usr/local/bin/dotnet
```

## tests

```
# name  folder  files  command
build   .       -            export HOME=/tmp/dotnet RestoreSources=/opt/nuget NuGetAudit=false EnableWindowsTargeting=true && mkdir -p $HOME && dotnet build -c Debug -nodeReuse:false -p:UseSharedCompilation=false -p:EnableSourceControlManagerQueries=false -p:EnableSourceLink=false -p:IncludeSourceRevisionInInformationalVersion=false ;; keep cpu=4
test    .       **/*.??proj  dotnet test {file} -c Debug --no-build ;; after=build cpu=2
```

## tests whole

```
# name  folder  files  command
build   .       -            export HOME=/tmp/dotnet RestoreSources=/opt/nuget NuGetAudit=false EnableWindowsTargeting=true && mkdir -p $HOME && dotnet build -c Debug -nodeReuse:false -p:UseSharedCompilation=false -p:EnableSourceControlManagerQueries=false -p:EnableSourceLink=false -p:IncludeSourceRevisionInInformationalVersion=false ;; keep cpu=4
test    .       -            dotnet test -c Debug --no-build ;; after=build cpu=4
```
