# frozen_string_literal: true

# Synthetic IHS health summary report text (#1339), laid out the way
# HSX^ORWRPBHS prints it and RpmsRpc::HealthSummary parses it: a page header
# (the confidentiality line, then the patient/type/page line), each section
# under a BREAK^APCHS0 banner (its heading centred between equal runs of
# dashes, (80-3-length)/2-1 long), and a closing "*** END " line. Synthetic
# data only.
module HealthSummaryReportText
  REPORT_WIDTH = 80
  CONFIDENTIALITY = "******* CONFIDENTIAL PATIENT INFORMATION -- 12/01/2026  9:00 AM  [DEMO] *******"
  END_LINE = "*** END  CONFIDENTIAL PATIENT INFORMATION -- 12/01/2026  9:00 AM  [DEMO] *******"
  FAULT_DETAIL = "The error was: HEADER+5^APCHS0, Global variable undefined: ^APCHSCTL(7,1,-%YDB-E-GVUNDEF"

  module_function

  def banner(heading)
    run = "-" * [ ((REPORT_WIDTH - 3 - heading.length) / 2) - 1, 0 ].max
    "#{run} #{heading} #{run}"
  end

  # The report text of `sections` ([{ name:, content: }]) for `type`.
  # ending: false leaves off the END line (a report cut off mid-way).
  def report(type, sections, ending: true)
    lines = [ CONFIDENTIALITY, "******** DEMO,ALICE #99901 <WA>   (#{type} SUMMARY)  pg 1 ********", "" ]
    Array(sections).each do |section|
      next unless section.is_a?(Hash)

      lines << banner(section[:name].to_s) << ""
      lines.concat(section[:content].to_s.split("\n"))
      lines << ""
    end
    lines << END_LINE if ending
    "#{lines.join("\n")}\n"
  end

  # A report that faulted after printing part of itself: a section, then
  # REPORT_FAULT and the error line HSX^ORWRPBHS prints, then the END line.
  def faulted_report(type, sections)
    complete = report(type, sections, ending: false)
    "#{complete}#{RpmsRpc::HealthSummary::REPORT_FAULT}\n#{FAULT_DETAIL}\n\n#{END_LINE}\n"
  end
end
