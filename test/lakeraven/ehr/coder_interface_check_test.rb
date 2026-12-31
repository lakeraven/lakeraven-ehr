# frozen_string_literal: true

require "test_helper"
require_relative "../../support/coder_interface"

class CoderInterfaceCheckTest < ActiveSupport::TestCase
  WS = "DEMOWS"
  OUT_NAME_PREFIX = "HL IHS A08 OUT 3M P "
  SENDER_NAME_PREFIX = "HL IHS 3M SENDER "

  class FakeReader
    attr_reader :calls

    def initialize(plan = {})
      @plan = plan
      @raised = plan[:raise]
      @calls = []
    end

    def lister(file:, fields:, flags:, part: nil, **)
      @calls << { file: file.to_s, fields: fields, flags: flags, part: part }
      raise @raised if @raised

      @plan.fetch(file.to_s, nil)
    end
  end

  def entry(name) = { ien: "1", pieces: [ name ] }

  def ok_page(*names)
    { entries: names.map { |n| entry(n) }, more: nil, error: false, data: true }
  end

  def assert_missing_entry_reason(result, file)
    refute result.present?
    assert_match(/\Acould not determine: /, result.reason)
    assert_match(/#{file}/, result.reason)
    assert_match(/missing|absent/i, result.reason)
    refute_match(/read failed|failed to read/i, result.reason)
  end

  def assert_lister_call(reader, file, name_prefix)
    call = reader.calls.find { |c| c[:file] == file }
    assert call, "expected lister call for file #{file}"
    assert_equal "@;.01", call[:fields]
    assert_equal "IP", call[:flags]
    assert call[:part].is_a?(String) && !call[:part].empty?
    assert name_prefix.start_with?(call[:part]), "expected part #{call[:part].inspect} to prefix #{name_prefix.inspect}"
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

  test "not present when a successful list has no matching GIS entry (build without the interface)" do
    [
      { "4000" => ok_page, "4004" => ok_page("HL IHS 3M SENDER #{WS}") },
      {
        "4000" => ok_page("HL IHS A08 OUT 3M P #{WS}"),
        "4004" => ok_page
      }
    ].each do |plan|
      result = CoderInterface.check(FakeReader.new(plan))

      file = plan["4000"][:entries].empty? ? "4000" : "4004"
      assert_missing_entry_reason(result, file)
    end
  end

  test "present when file 4000 and 4004 agree on one workstation among several listed rows" do
    reader = FakeReader.new(
      "4000" => ok_page("#{OUT_NAME_PREFIX}WSA", "#{OUT_NAME_PREFIX}WSB"),
      "4004" => ok_page("#{SENDER_NAME_PREFIX}WSB")
    )
    result = CoderInterface.check(reader)

    assert result.present?
    assert_nil result.reason
  end

  test "lists file 4000 and 4004 with expected FileMan lister arguments" do
    reader = FakeReader.new(
      "4000" => ok_page("HL IHS A08 OUT 3M P #{WS}"),
      "4004" => ok_page("HL IHS 3M SENDER #{WS}")
    )
    CoderInterface.check(reader)

    assert_equal %w[4000 4004], reader.calls.map { |c| c[:file] }.sort
    assert_lister_call(reader, "4000", OUT_NAME_PREFIX)
    assert_lister_call(reader, "4004", SENDER_NAME_PREFIX)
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
