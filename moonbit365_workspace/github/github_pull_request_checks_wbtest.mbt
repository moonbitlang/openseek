///|
#cfg(target="native")
async test "concurrent workspaces use their own gh environment through pagination" {
  if @async.platform is Windows {
    return
  }
  let root = @fs.realpath(@fs.tmpdir(prefix="pr-checks-env"))
  defer @fs.remove(root, recursive=true)
  let head = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  let url = "https://github.com/example/project/pull/1"
  let script =
    #|#!/bin/sh
    #|set -eu
    #|test "$HOME" = "$PWD"
    #|test -z "${GIT_DIR+x}"
    #|test -z "${GH_ENTERPRISE_TOKEN+x}"
    #|account=$(/bin/cat "$HOME/login")
    #|test "$account" = "${PWD##*/}"
    #|if [ "$1" = api ]; then
    #|  : > entered
    #|  i=0
    #|  while [ ! -f "$PEER/entered" ]; do
    #|    i=$((i + 1)); [ "$i" -lt 300 ] || exit 1
    #|    /bin/sleep 0.02
    #|  done
    #|  if [ "$account" = a ]; then more=false; else more=true; fi
    #|  printf '{"data":{"pr0":{"pullRequest":{"state":"OPEN","headRefOid":"%s","commits":{"nodes":[{"commit":{"oid":"%s","statusCheckRollup":{"contexts":{"pageInfo":{"hasNextPage":%s},"nodes":[]}}}}]}}}}}\n' "$HEAD" "$HEAD" "$more"
    #|else
    #|  test "$1 $2 $account" = 'pr view b'
    #|  printf '{"state":"OPEN","headRefOid":"%s","statusCheckRollup":[{"__typename":"StatusContext","state":"FAILURE"}]}\n' "$HEAD"
    #|fi
  let bin = "\{root}/bin"
  @fs.mkdir(bin)
  // Only cp opens the executable for writing. Concurrent test processes
  // cannot inherit a writable handle to it and cause ETXTBSY on Linux.
  let source = "\{root}/gh.sh"
  @fs.write_text(source, script, permission=0o755)
  let copy = @process.run("/bin/cp", [source, "\{bin}/gh"], stdin=Empty)
  assert_eq(copy.exit_code, 0)
  let homes = ["\{root}/a", "\{root}/b"]
  for i, home in homes {
    @fs.mkdir(home)
    @fs.write_text("\{home}/login", if i == 0 { "a" } else { "b" })
  }
  @async.with_task_group(group => {
    for i, home in homes {
      group.spawn_bg(() => {
        let env = {
          "PATH": bin,
          "HOME": home,
          "PEER": homes[1 - i],
          "HEAD": head,
          "GIT_DIR": "irrelevant",
          "GH_ENTERPRISE_TOKEN": "other-host",
        }
        let result = pull_request_checks_batch(home, [url], env~)
        assert_eq(env.get("GIT_DIR"), Some("irrelevant"))
        assert_eq(env.get("GH_ENTERPRISE_TOKEN"), Some("other-host"))
        match result.get(url) {
          Some(ChecksOpen(head=returned, checks~)) => {
            assert_eq(returned, head)
            if i == 0 {
              assert_true(checks is ChecksWaiting(retrying=false))
            } else {
              assert_true(checks is ChecksFailed)
            }
          }
          Some(ChecksUnavailable(detail)) => fail(detail)
          _ => fail("expected open PR")
        }
      })
    }
  })
}
