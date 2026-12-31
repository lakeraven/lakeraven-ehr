# frozen_string_literal: true

require "rpms_rpc/api/ddr_fileman"

# Both GIS entries are required: OUT^APCD3M (APCD3M.m) returns silently with
# no "HL IHS 3M SENDER <ws>" process, and THREEM^BHLEVENT calls
# ^INHF("HL IHS A08 OUT 3M P "_ws).
module CoderInterface
  Result = Data.define(:present?, :reason)

  FILES = {
    "4000" => "HL IHS A08 OUT 3M P ",
    "4004" => "HL IHS 3M SENDER "
  }.freeze

  def self.check(reader = RpmsRpc::DdrFileman)
    listed_file = FILES.keys.first
    ids = {}
    truncated = {}
    FILES.each do |file, part|
      listed_file = file
      outcome = list_workstations(reader, file, part)
      return outcome if outcome.is_a?(Result)

      ids[file], truncated[file] = outcome
    end

    presence(ids, truncated)
  rescue StandardError => e
    undetermined(listed_file, "read raised #{e.class}")
  end

  def self.list_workstations(reader, file, part)
    reply = reader.lister(file: file, fields: "@;.01", flags: "IP", part: part)
    return undetermined(file, "the list could not be read") unless readable?(reply)

    [ workstation_ids(reply, part), !reply[:more].nil? ]
  end
  private_class_method :list_workstations

  def self.readable?(reply)
    reply.is_a?(Hash) && reply[:error] != true && reply[:data] != false
  end
  private_class_method :readable?

  def self.workstation_ids(reply, part)
    reply[:entries].filter_map do |entry|
      name = entry[:pieces].first.to_s
      next unless name.start_with?(part)

      ws = name.delete_prefix(part)
      ws unless ws.strip.empty?
    end
  end
  private_class_method :workstation_ids

  def self.presence(ids, truncated)
    return Result.new(true, nil) if (ids["4000"] & ids["4004"]).any?

    file = truncated_file(truncated)
    return undetermined(file, "the list is truncated") if file

    missing_or_mismatch(ids)
  end
  private_class_method :presence

  def self.truncated_file(truncated)
    FILES.keys.find { |file| truncated[file] }
  end
  private_class_method :truncated_file

  def self.missing_or_mismatch(ids)
    if ids["4000"].any? && ids["4004"].any?
      Result.new(false, "could not determine: file 4004 names a different workstation")
    else
      file = FILES.keys.find { |key| ids[key].empty? }
      Result.new(false, "could not determine: file #{file} is missing the GIS entry")
    end
  end
  private_class_method :missing_or_mismatch

  def self.undetermined(file, detail)
    Result.new(false, "could not determine: file #{file} #{detail}")
  end
  private_class_method :undetermined
end
