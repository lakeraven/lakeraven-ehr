# Cucumber gateway stubs

`features/support/gateway_stubs.rb` is the Cucumber helper. It mixes
`GatewayStubs` (`test/support/gateway_stubs.rb`) into the World. A `Before`
hook calls `begin_gateway_stubs`; an `After` hook calls
`restore_gateway_stubs`, which runs every restore proc in reverse order and
then re-raises the first error. The list those procs live on is
`@gateway_stubs`.

## Per-scenario class-method stub

Use this when a step replaces a class method on an app or RPC class for the
rest of one scenario.

`stub_gateway(klass, method, value)` ignores its arguments and returns
`value`. Use it for a fixed answer. `stub_gateway_method(klass, method) { |args| ... }`
installs the block as the method. Use it when the answer is keyed on the
arguments, when the method should raise, or when it filters. Keep the
parameter list the real caller uses.

Both append a restore proc. The `After` hook runs those procs last-in
first-out, so a second stub of the same method comes off first and the
original method is what remains. Either call outside a scenario raises
`GatewayStubs::NoScenarioError` (the message names `klass.method` and says
stubs are installed in a step) and does not replace the method.
`stub_gateway_method` without a block raises `ArgumentError` and leaves the
method and the stack untouched.

Do not call `define_singleton_method` on an app class from a step. For an
absence or an error, pass `nil`, `[]`, or a block that raises. A stub must
not default to a successful or non-empty result.

`@gateway_stubs << proc` remains for a restore the helper cannot express
(`features/step_definitions/part2_boundary_steps.rb`).

Scenario state in globals is out of bounds, except clinical reconciliation
(#278).

## Constructor-injected fake

Use this when the service takes its gateway in the constructor, so the
production class is never replaced. `features/step_definitions/vitals_entry_steps.rb`
passes a `FakeVitalGateway` into `VitalsEntryService`. `test/support/fake_gateway.rb`
is the minitest form: one method, every call recorded, the return value
either fixed or a Proc.

## Not a stub pattern

`RpmsRpc.mock!` is the default backend, not a gateway stub. The suite
installs that backend with `RpmsStandIn.install_baseline!`
(`test/test_helper.rb`); rpms-rpc no longer defines `RpmsRpc.mock!`. Leave
the stand-in in place. Stub a gateway method only when a scenario needs a
different answer.

## Not yet converted (#321)

These step files still replace a class method by hand:

- `features/step_definitions/clinical_reconciliation_steps.rb` —
  `AllergyIntolerance.for_patient`. Scenario state for this file stays put
  (#278).
- `features/step_definitions/in_clinic_consent_steps.rb` —
  `AuthenticationService.new`, installed with
  `StubHelpers.install_singleton_stub` in the tagged `Before` and restored
  in its own `After`.
- `features/step_definitions/onc_transitions_of_care_steps.rb` —
  `Part2EgressFilter.call`, swapped with `define_method` and restored in an
  `ensure`. `Patient.find_by_dfn` in the same step already uses
  `stub_gateway`.
- `features/step_definitions/part2_boundary_steps.rb` —
  `RpmsRpc::Problem.add` and `Part2EgressFilter.call`, with manual
  `@gateway_stubs` procs.
- `features/step_definitions/session_and_audit_steps.rb` — `stub_rpms`
  installs a placeholder value, then replaces it with
  `define_singleton_method`.
