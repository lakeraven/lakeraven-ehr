# frozen_string_literal: true

require "test_helper"
require "set"

# #1044: docs/certification/uscdi-v3.md maps USCDI v3 elements to serializers.
class UscdiV3MappingTest < ActiveSupport::TestCase
  DOCS = Lakeraven::EHR::Engine.root.join("docs/certification/uscdi-v3.md")
  VALID_STATUSES = [ "served", "partly served", "not served" ].freeze

  test "uscdi-v3.md maps every element with valid serializers and gaps" do
    assert_predicate DOCS, :exist?, "missing #{DOCS}"
    errors = uscdi_mapping_errors(File.read(DOCS))
    assert_empty errors, errors.join("\n")
  end

  test "mapping checker flags nonexistent serializer paths" do
    table = <<~MD
      | Class | Element | US Core 6.1.0 path | Serializer | Status | Gap / issue |
      | --- | --- | --- | --- | --- | --- |
      | Patient | name | Patient.name | `no/such/file.rb` | served | |
    MD
    errors = uscdi_mapping_errors(table)
    assert(errors.any? { |m| m.include?("name") && m.include?("no/such/file.rb") },
           "expected failure mentioning element and path, got: #{errors.inspect}")
  end

  private

  def uscdi_mapping_errors(content, root: Lakeraven::EHR::Engine.root)
    rows = extract_rows(content)
    errors = []
    rows.each do |class_name, element, _us_core, serializer, status, gap|
      unless VALID_STATUSES.include?(status)
        errors << "invalid status #{status.inspect} for #{class_name}/#{element}"
        next
      end
      case status
      when "served", "partly served"
        paths = serializer_paths(serializer)
        if paths.empty?
          errors << "missing serializer path for #{element} (#{class_name})"
        else
          paths.each { |path| errors.concat(path_errors(element, path, root)) }
        end
      when "not served"
        errors << "not served #{class_name}/#{element} must link issue (#<number>)" unless gap.match?(/#\d+/)
      end
    end
    pairs = rows.map { |r| r.first(2) }
    class_names = rows.map(&:first)
    errors << "expected 94 element rows, got #{rows.size}" unless rows.size == 94
    errors << "expected 19 classes, got #{class_names.uniq.size}" unless class_names.uniq.size == 19
    errors << "duplicate (Class, Element) pairs present" if pairs.uniq.size != pairs.size
    errors
  end

  def extract_rows(content)
    rows = []
    in_table = false
    content.each_line do |line|
      stripped = line.strip
      if stripped.start_with?("| Class |")
        in_table = true
        next
      end
      unless in_table && stripped.start_with?("|")
        in_table = false
        next
      end
      cells = stripped.split("|", -1).map(&:strip)[1..-2]
      next if cells.first == "Class" || cells.all? { |c| c.match?(/\A-+:?\z/) }
      rows << cells if cells.size == 6
    end
    rows
  end

  def serializer_paths(serializer)
    serializer.scan(/`([^`]+)`/).flatten.map { |p| p.sub(/:\d+\z/, "").sub(/#\w+\z/, "") }
  end

  def path_errors(element, path, root)
    return [ "invalid path #{path.inspect} for #{element}" ] if path.start_with?("/") || path.include?("..")

    root.join(path).file? ? [] : [ "#{element}: #{path} is not an existing file" ]
  end
end
