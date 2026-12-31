# frozen_string_literal: true

require "test_helper"
require "cucumber/core/test/result"
require_relative "../../support/coder_interface"
require_relative "../../support/live_stack"

class CoderInterfaceCheckTest < ActiveSupport::TestCase
  WS = "DEMOWS"
  OUT_NAME_PREFIX = "HL IHS A08 OUT 3M P "
  SENDER_NAME_PREFIX = "HL IHS 3M SENDER "
  CODER_NAME_PREFIX = "HL IHS 3M CODER "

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

  def gis_entry(name, active: "1")
    { ien: "1", pieces: [ name, active ] }
  end

  def dest_entry(name)
    { ien: "1", pieces: [ name ] }
  end

  def ok_gis_page(*names, active: "1")
    { entries: names.map { |n| gis_entry(n, active: active) }, more: nil, error: false, data: true }
  end

  def ok_dest_page(*names)
    { entries: names.map { |n| dest_entry(n) }, more: nil, error: false, data: true }
  end

  def present_plan(ws)
    {
      "4000" => ok_gis_page("#{OUT_NAME_PREFIX}#{ws}"),
      "4004" => ok_gis_page("#{SENDER_NAME_PREFIX}#{ws}"),
      "4005" => ok_dest_page("#{CODER_NAME_PREFIX}#{ws}")
    }
  end

  def assert_missing_entry_reason(result, file)
    refute result.present?
    assert_match(/\Acould not determine: /, result.reason)
    assert_match(/#{file}/, result.reason)
    assert_match(/missing|absent/i, result.reason)
    refute_match(/read failed|failed to read/i, result.reason)
  end

  def assert_inactive_reason(result, file)
    refute result.present?
    assert_match(/\Acould not determine: file #{file} /, result.reason)
    assert_match(/inactive/i, result.reason)
  end

  def assert_lister_call(reader, file, name_prefix, fields:)
    call = reader.calls.find { |c| c[:file] == file }
    assert call, "expected lister call for file #{file}"
    assert_equal fields, call[:fields]
    assert_equal "IP", call[:flags]
    assert call[:part].is_a?(String) && !call[:part].empty?
    assert name_prefix.start_with?(call[:part]), "expected part #{call[:part].inspect} to prefix #{name_prefix.inspect}"
  end

  test "present when file 4000, 4004, and 4005 name the same workstation" do
    result = CoderInterface.check(FakeReader.new(present_plan(WS)))

    assert result.present?
    assert_nil result.reason
  end

  test "not present when the OUT transaction type is missing on file 4000" do
    reader = FakeReader.new(
      "4004" => ok_gis_page("#{SENDER_NAME_PREFIX}#{WS}"),
      "4005" => ok_dest_page("#{CODER_NAME_PREFIX}#{WS}")
    )
    result = CoderInterface.check(reader)

    refute result.present?
    assert_match(/\Acould not determine: /, result.reason)
    assert_match(/4000/, result.reason)
  end

  test "not present when the sender is missing or names a different workstation on file 4004" do
    reader = FakeReader.new(
      "4000" => ok_gis_page("#{OUT_NAME_PREFIX}#{WS}"),
      "4004" => ok_gis_page("#{SENDER_NAME_PREFIX}OTHERWS"),
      "4005" => ok_dest_page("#{CODER_NAME_PREFIX}#{WS}")
    )
    result = CoderInterface.check(reader)

    refute result.present?
    assert_match(/\Acould not determine: /, result.reason)
    assert_match(/4004/, result.reason)
  end

  test "not present when a successful list has no matching GIS entry (build without the interface)" do
    [
      {
        "4000" => ok_gis_page,
        "4004" => ok_gis_page("#{SENDER_NAME_PREFIX}#{WS}"),
        "4005" => ok_dest_page("#{CODER_NAME_PREFIX}#{WS}")
      },
      {
        "4000" => ok_gis_page("#{OUT_NAME_PREFIX}#{WS}"),
        "4004" => ok_gis_page,
        "4005" => ok_dest_page("#{CODER_NAME_PREFIX}#{WS}")
      }
    ].each do |plan|
      result = CoderInterface.check(FakeReader.new(plan))

      file = plan["4000"][:entries].empty? ? "4000" : "4004"
      assert_missing_entry_reason(result, file)
    end
  end

  test "present when file 4000, 4004, and 4005 agree on one workstation among several listed rows" do
    reader = FakeReader.new(
      "4000" => ok_gis_page("#{OUT_NAME_PREFIX}WSA", "#{OUT_NAME_PREFIX}WSB"),
      "4004" => ok_gis_page("#{SENDER_NAME_PREFIX}WSB"),
      "4005" => ok_dest_page("#{CODER_NAME_PREFIX}WSB", "#{CODER_NAME_PREFIX}WSA")
    )
    result = CoderInterface.check(reader)

    assert result.present?
    assert_nil result.reason
  end

  test "lists files 4000, 4004, and 4005 with expected FileMan lister arguments" do
    reader = FakeReader.new(present_plan(WS))
    CoderInterface.check(reader)

    assert_equal %w[4000 4004 4005], reader.calls.map { |c| c[:file] }.sort
    assert_lister_call(reader, "4000", OUT_NAME_PREFIX, fields: "@;.01;.05I")
    assert_lister_call(reader, "4004", SENDER_NAME_PREFIX, fields: "@;.01;.02I")
    assert_lister_call(reader, "4005", CODER_NAME_PREFIX, fields: "@;.01")
  end

  test "not present for names without a workstation id or near-miss GIS names" do
    dest = ok_dest_page("#{CODER_NAME_PREFIX}#{WS}")
    [
      [ ok_gis_page("HL IHS A08 OUT 3M P"), ok_gis_page("#{SENDER_NAME_PREFIX}#{WS}"), dest ],
      [ ok_gis_page("#{OUT_NAME_PREFIX}#{WS}"), ok_gis_page("HL IHS A08 OUT 3M"), dest ],
      [ ok_gis_page("HL IHS A08 IN 3M P #{WS}"), ok_gis_page("#{SENDER_NAME_PREFIX}#{WS}"), dest ]
    ].each do |four_thousand, four_thousand_four, four_thousand_five|
      result = CoderInterface.check(
        FakeReader.new("4000" => four_thousand, "4004" => four_thousand_four, "4005" => four_thousand_five)
      )

      refute result.present?, "expected absent for #{four_thousand[:entries].first[:pieces].first.inspect}"
      assert_match(/\Acould not determine: /, result.reason)
    end
  end

  test "not present when the OUT transaction type is inactive on file 4000" do
    tail = {
      "4004" => ok_gis_page("#{SENDER_NAME_PREFIX}#{WS}"),
      "4005" => ok_dest_page("#{CODER_NAME_PREFIX}#{WS}")
    }
    %w[0 ""].each do |active_flag|
      result = CoderInterface.check(
        FakeReader.new(tail.merge("4000" => ok_gis_page("#{OUT_NAME_PREFIX}#{WS}", active: active_flag)))
      )

      assert_inactive_reason(result, "4000")
    end

    missing_activity = {
      entries: [ { ien: "1", pieces: [ "#{OUT_NAME_PREFIX}#{WS}" ] } ],
      more: nil, error: false, data: true
    }
    assert_inactive_reason(
      CoderInterface.check(FakeReader.new(tail.merge("4000" => missing_activity))),
      "4000"
    )
  end

  test "not present when the sender is inactive on file 4004" do
    reader = FakeReader.new(
      "4000" => ok_gis_page("#{OUT_NAME_PREFIX}#{WS}"),
      "4004" => ok_gis_page("#{SENDER_NAME_PREFIX}#{WS}", active: "0"),
      "4005" => ok_dest_page("#{CODER_NAME_PREFIX}#{WS}")
    )
    result = CoderInterface.check(reader)

    assert_inactive_reason(result, "4004")
  end

  test "not present when the GIS destination is missing on file 4005" do
    reader = FakeReader.new(
      "4000" => ok_gis_page("#{OUT_NAME_PREFIX}#{WS}"),
      "4004" => ok_gis_page("#{SENDER_NAME_PREFIX}#{WS}"),
      "4005" => ok_dest_page
    )
    result = CoderInterface.check(reader)

    refute result.present?
    assert_match(/\Acould not determine: /, result.reason)
    assert_match(/4005/, result.reason)
    assert_match(/missing|absent/i, result.reason)
  end

  test "not present when file 4005 names a different workstation than 4000 and 4004" do
    reader = FakeReader.new(
      "4000" => ok_gis_page("#{OUT_NAME_PREFIX}#{WS}"),
      "4004" => ok_gis_page("#{SENDER_NAME_PREFIX}#{WS}"),
      "4005" => ok_dest_page("#{CODER_NAME_PREFIX}OTHERWS")
    )
    result = CoderInterface.check(reader)

    refute result.present?
    assert_match(/\Acould not determine: /, result.reason)
    assert_match(/4005/, result.reason)
  end

  test "re-raises Skipped and LiveStack::NotRun without turning them into a reason" do
    skipped = Cucumber::Core::Test::Result::Skipped.new("stack not run")
    assert_raises(Cucumber::Core::Test::Result::Skipped) do
      CoderInterface.check(FakeReader.new(raise: skipped))
    end

    not_run = LiveStack::NotRun.new("persona refused")
    assert_raises(LiveStack::NotRun) do
      CoderInterface.check(FakeReader.new(raise: not_run))
    end
  end

  test "not present when a file list is nil, errored, not data, truncated, or the reader raises" do
    secret = "broker socket reset XYZZY"
    sender = ok_gis_page("#{SENDER_NAME_PREFIX}#{WS}")
    dest = ok_dest_page("#{CODER_NAME_PREFIX}#{WS}")

    [
      { "4000" => nil, "4004" => sender, "4005" => dest },
      { "4000" => { entries: [], more: nil, error: true, data: false }, "4004" => sender, "4005" => dest },
      { "4000" => { entries: [], more: nil, error: false, data: false }, "4004" => sender, "4005" => dest },
      {
        "4000" => { entries: [ gis_entry("HL IHS A08 OUT 3M") ], more: "1", error: false, data: true },
        "4004" => sender,
        "4005" => dest
      }
    ].each do |plan|
      result = CoderInterface.check(FakeReader.new(plan))

      refute result.present?
      assert_match(/\Acould not determine: /, result.reason)
      assert_match(/4000|4004|4005/, result.reason)
    end

    result = CoderInterface.check(FakeReader.new(raise: RuntimeError.new(secret)))

    refute result.present?
    assert_match(/\Acould not determine: /, result.reason)
    refute_includes result.reason, secret
  end
end
