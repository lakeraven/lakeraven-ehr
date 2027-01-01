# frozen_string_literal: true

require "cucumber/core/test/result"
require "rpms_rpc/api/ddr_fileman"

# BHL3MS wires three FileMan entries for the 3M coder interface: GIS
# transaction type "HL IHS A08 OUT 3M P <ws>" (#4000), GIS process
# "HL IHS 3M SENDER <ws>" (#4004), and destination "HL IHS 3M CODER <ws>"
# (#4005). OUT^APCD3M (APCD3M.m) returns silently with no sender process.
# THREEM^BHLEVENT calls ^INHF("HL IHS A08 OUT 3M P "_ws); ^INHF quits when
# that transaction type is inactive.
module CoderInterface
  Result = Data.define(:present?, :reason)

  FILES = {
    "4000" => { part: "HL IHS A08 OUT 3M P ", fields: "@;.01;.05I", gis: true },
    "4004" => { part: "HL IHS 3M SENDER ", fields: "@;.01;.02I", gis: true },
    "4005" => { part: "HL IHS 3M CODER ", fields: "@;.01", gis: false }
  }.freeze

  def self.check(reader = RpmsRpc::DdrFileman)
    listed_file = FILES.keys.first
    listed = {}
    FILES.each do |file, spec|
      listed_file = file
      outcome = list_file(reader, file, spec)
      return outcome if outcome.is_a?(Result)

      listed[file] = outcome
    end

    presence(listed)
  rescue Cucumber::Core::Test::Result::Skipped
    raise
  rescue StandardError => e
    undetermined(listed_file, "read raised #{e.class}")
  end

  def self.list_file(reader, file, spec)
    reply = reader.lister(file: file, fields: spec[:fields], flags: "IP", part: spec[:part])
    return undetermined(file, "the list could not be read") unless readable?(reply)

    named, active = workstation_ids(reply, spec)
    { named: named, active: active, truncated: !reply[:more].nil? }
  end
  private_class_method :list_file

  def self.readable?(reply)
    reply.is_a?(Hash) && reply[:error] != true && reply[:data] != false
  end
  private_class_method :readable?

  def self.workstation_ids(reply, spec)
    named = []
    active = []
    reply[:entries].each do |entry|
      pieces = entry[:pieces]
      name = pieces.first.to_s
      next unless name.start_with?(spec[:part])

      ws = name.delete_prefix(spec[:part])
      next if ws.strip.empty?

      named << ws
      active << ws if !spec[:gis] || pieces[1].to_s == "1"
    end
    [ named, active ]
  end
  private_class_method :workstation_ids

  def self.presence(listed)
    return Result.new(true, nil) if present_workstation?(listed)

    file = FILES.keys.find { |key| listed[key][:truncated] }
    return undetermined(file, "the list is truncated") if file

    inactive = FILES.keys.find { |key| FILES[key][:gis] && inactive?(listed[key]) }
    return undetermined(inactive, "the GIS entry is inactive") if inactive

    missing_or_mismatch(listed)
  end
  private_class_method :presence

  def self.present_workstation?(listed)
    (listed["4000"][:active] & listed["4004"][:active] & listed["4005"][:named]).any?
  end
  private_class_method :present_workstation?

  def self.inactive?(listed)
    (listed[:named] - listed[:active]).any?
  end
  private_class_method :inactive?

  def self.missing_or_mismatch(listed)
    file = FILES.keys.find { |key| listed[key][:named].empty? }
    return Result.new(false, "could not determine: file #{file} is missing the GIS entry") if file

    if (listed["4000"][:named] & listed["4004"][:named]).empty?
      Result.new(false, "could not determine: file 4004 names a different workstation")
    else
      Result.new(false, "could not determine: file 4005 names a different workstation")
    end
  end
  private_class_method :missing_or_mismatch

  def self.undetermined(file, detail)
    Result.new(false, "could not determine: file #{file} #{detail}")
  end
  private_class_method :undetermined
end
