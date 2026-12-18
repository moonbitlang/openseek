# OpenSeek Agent Improvement Guide

Validate the delivered tool the way a user will call it. Passing library tests
and a clean build can still hide contract failures:

- a CLI accepts inline JSON even though the task requested file paths
- `moon run` reports success while the built native binary exits nonzero
- failure output leaks `Failure(...)`, abort output, or stack traces
- generated tests pass, but README commands or stdin/file modes are not proven
- broad tool output or native build artifacts flood context and stop the run

Use prompts to explain the contract and independent checks to show whether the
agent met it. A useful failure report identifies the violated expectation and
shows just enough evidence to guide the next edit.

## Semantic CLI Validation

Check stdout, stderr, and exit status independently. When users will run a
native binary, repeat the probes against that binary rather than relying on
`moon run` alone.

### Example: conflict reporting

For a semver resolver whose conflict mode must print exactly one compact JSON
object and exit nonzero, check both the process result and the object:

```text
command:
  moon run --target native cmd/resolve -- fixtures/conflict.json

assert:
  exit code is nonzero
  stdout is one JSON object
  stdout.ok == false
  stdout.error is a string containing the conflicted package
  stdout does not contain "Failure("
  stdout does not contain "Panic"
  stderr is empty, or only contains accepted moon wrapper text
```

### Example: file arguments

For JSON Schema, use fixtures that distinguish reading a file from parsing the
argument itself as JSON:

```text
setup:
  fixtures/schema_string.json contains {"type":"string"}
  fixtures/valid_string.json contains "hello"

command:
  moon run --target native cmd/main -- \
    fixtures/schema_string.json fixtures/valid_string.json

assert:
  stdout JSON says valid == true
  stdout does not include the literal file path
  stdout does not include "Invalid character"
```

### Structured assertions

A reusable acceptance check can express the contract with these fields:

- `command`: array of argv, not a shell string
- `stdin`: optional string
- `expected_exit`: `zero`, `nonzero`, or exact integer
- `stdout_format`: `json`, `json_lines`, `text`, or `empty`
- `stdout_predicates`: path/value checks such as `ok == true`
- `forbidden_stdout`: strings such as `Failure(`, `Panic`, generated C markers
- `stderr_policy`: `empty`, `allow_moon_wrapper`, or explicit predicates
- `compare_native_binary`: optional check that the built binary behaves like
  `moon run`

Report specific mismatches, such as “expected one JSON object, found trailing
runtime output,” rather than returning a large raw command dump.

## CLI And Error-Handling Cookbook

Document each CLI pattern with its inputs, output channel, and failure behavior.
For example:

```text
Pattern: file argument with stdin fallback

Inputs:
  cmd/tool -- input.json
  echo '{"a":1}' | cmd/tool

Required behavior:
  file mode reads the file contents, not the path string
  stdin mode reads all stdin when no file is provided
  success writes one compact JSON value to stdout
  expected domain failure writes one compact JSON error to stdout or stderr,
  according to the task contract, and exits nonzero without abort stack output
```

Call out mistakes that can pass library tests:

- treating `@env.args()[0]` as the user file when it is the generated native path
- using `abort("...")` for normal user input errors
- printing debug or generated native output before the JSON result
- validating only a hardcoded fixture inside `main`

## Shape Semantic Docs And Source Output

Bound documentation, source reads, and command output. Return enough context
to choose the next edit, with a way to request more. For example:

```text
semantic doc @json.Json

response:
  summary
  constructors
  parse/inspect helpers
  top 10 relevant methods
  "ask for page 2" marker when more exists
```

For definitions:

```text
semantic peek_def @io.Data::text

response:
  exact signature
  20 lines around the definition
  package/import hint
```

## Manifest, Debug, And Edit Guardrails

Check manifest writes immediately, especially when replacing an existing file:

```text
after writing moon.mod or moon.pkg:
  verify current moon.mod syntax
  verify package imports/options still include required dependencies
  run moon check on the affected package
```

Distinguish the current `moon.mod` format from legacy `moon.mod.json`. Keep
temporary experiments outside deliverable packages so that debug entry points
and probe tests do not ship with the result.

When an edit fails, return compact repair context instead of dumping the file:

```text
old_string not found:
  file changed since last read: yes
  closest matching line: 142
  nearby 8 lines
```

## Definition Of Success

For each applicable requirement, record the evidence in the eval summary:

- `moon check` and `moon test` pass
- file-mode CLI probes pass
- stdin-mode CLI probes pass
- failure-mode CLI probes return the expected exit behavior
- stdout is machine-parseable and clean
- stderr is clean or explicitly allowed
- README commands are executed, not merely written
- no debug files remain in deliverable packages
- logs stay small enough that context never becomes the reason a run fails
