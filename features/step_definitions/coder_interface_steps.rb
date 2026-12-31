# frozen_string_literal: true

require_relative "../../test/support/coder_interface"

# Successful complete FileMan lists with no 3M GIS row. Injected into
# CoderInterface.check; no production class is stubbed.
class CoderInterfaceAbsentReader
  def lister(file:, fields:, flags:, part: nil, **)
    { entries: [], more: nil, error: false, data: true }
  end
end

module CoderInterfaceSteps
  def gate_coder_interface!(reader = RpmsRpc::DdrFileman)
    result = CoderInterface.check(reader)
    unless result.present?
      warn "[coder interface] #{result.reason}"
      @live_stack_reason = result.reason
      skip_this_scenario(result.reason)
    end

    pending "the coder interface is present; the outbound/return comparison is not built yet (issue #1387)"
  end
end
World(CoderInterfaceSteps)

Given("a synthetic patient and a visit with two diagnoses written through the engine") do
  skip_this_scenario("could not determine: not a live broker") unless LIVE_RPMS

  RpmsRpc.client.with_context("CIAV VUECENTRIC") { gate_coder_interface! }
end

Given("a returned message with DG1 and PR1 segments for that visit") do
  skip_this_scenario("could not determine: not a live broker") unless LIVE_RPMS

  RpmsRpc.client.with_context("CIAV VUECENTRIC") { gate_coder_interface! }
end

When("the coder interface builds its outbound message for that visit \\(OUT^APCD3M)") do
  pending
end

Then("the message has PID, PV1 with the visit IEN, and one DG1 per diagnosis with its provider narrative") do
  pending
end

When("it is processed \\(IN^APCD3M) and filed") do
  pending
end

Then("the visit's V POV entries carry the returned ICD-10-CM codes") do
  pending
end

Given("a build without the GIS transaction for the coder interface") do
  @coder_interface_reader = CoderInterfaceAbsentReader.new
end

When("the test runs") do
  gate_coder_interface!(@coder_interface_reader)
rescue Cucumber::Core::Test::Result::Skipped => skipped
  @coder_interface_skip_message = skipped.message
end

Then("it reports {string} and does not pass") do |phrase|
  refute_nil @coder_interface_skip_message
  assert @coder_interface_skip_message.start_with?(phrase)
end
