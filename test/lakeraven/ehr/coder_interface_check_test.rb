# frozen_string_literal: true

require "test_helper"
require_relative "../../support/coder_interface"

class CoderInterfaceCheckTest < ActiveSupport::TestCase
  WS = "DEMOWS"

  class FakeReader
    def initialize(plan = {})
      @plan = plan
      @raised = plan[:raise]
    end

    def lister(file:, fields:, flags:, part: nil, **)
      raise @raised if @raised

      @plan.fetch(file.to_s, nil)
    end
  end

  def entry(name) = { ien: "1", pieces: [ name ] }

  def ok_page(*names)
    { entries: names.map { |n| entry(n) }, more: nil, error: false, data: true }
  end

  test "present when file 4000 and 4004 name the same workstation" do
    reader = FakeReader.new(
      "4000" => ok_page("HL IHS A08 OUT 3M P #{WS}"),
      "4004" => ok_page("HL IHS 3M SENDER #{WS}")
    )
    result = CoderInterface.check(reader)

    assert result.present?
    assert_nil result.reason
  end

  test "not present when the OUT transaction type is missing on file 4000" do
    reader = FakeReader.new("4004" => ok_page("HL IHS 3M SENDER #{WS}"))
    result = CoderInterface.check(reader)

    refute result.present?
    assert_match(/\Acould not determine: /, result.reason)
    assert_match(/4000/, result.reason)
  end

  test "not present when the sender is missing or names a different workstation on file 4004" do
    reader = FakeReader.new(
      "4000" => ok_page("HL IHS A08 OUT 3M P #{WS}"),
      "4004" => ok_page("HL IHS 3M SENDER OTHERWS")
    )
    result = CoderInterface.check(reader)

    refute result.present?
    assert_match(/\Acould not determine: /, result.reason)
    assert_match(/4004/, result.reason)
  end

  test "not present for names without a workstation id or near-miss GIS names" do
    [
      [ ok_page("HL IHS A08 OUT 3M P"), ok_page("HL IHS 3M SENDER #{WS}") ],
      [ ok_page("HL IHS A08 OUT 3M P #{WS}"), ok_page("HL IHS A08 OUT 3M") ],
      [ ok_page("HL IHS A08 IN 3M P #{WS}"), ok_page("HL IHS 3M SENDER #{WS}") ]
    ].each do |four_thousand, four_thousand_four|
      result = CoderInterface.check(FakeReader.new("4000" => four_thousand, "4004" => four_thousand_four))

      refute result.present?, "expected absent for #{four_thousand[:entries].first[:pieces].first.inspect}"
      assert_match(/\Acould not determine: /, result.reason)
    end
  end

  test "not present when a file list is nil, errored, not data, truncated, or the reader raises" do
    secret = "broker socket reset XYZZY"

    [
      { "4000" => nil, "4004" => ok_page("HL IHS 3M SENDER #{WS}") },
      { "4000" => { entries: [], more: nil, error: true, data: false }, "4004" => ok_page("HL IHS 3M SENDER #{WS}") },
      { "4000" => { entries: [], more: nil, error: false, data: false }, "4004" => ok_page("HL IHS 3M SENDER #{WS}") },
      {
        "4000" => { entries: [ entry("HL IHS A08 OUT 3M") ], more: "1", error: false, data: true },
        "4004" => ok_page("HL IHS 3M SENDER #{WS}")
      }
    ].each do |plan|
      result = CoderInterface.check(FakeReader.new(plan))

      refute result.present?
      assert_match(/\Acould not determine: /, result.reason)
      assert_match(/4000|4004/, result.reason)
    end

    result = CoderInterface.check(FakeReader.new(raise: RuntimeError.new(secret)))

    refute result.present?
    assert_match(/\Acould not determine: /, result.reason)
    refute_includes result.reason, secret
  end
end