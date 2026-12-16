# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    # Pins the document contract for docs/go-live-playbook.md (lakeraven-ehr#178).
    class GoLivePlaybookTest < ActiveSupport::TestCase
      PLAYBOOK = Engine.root.join("docs/go-live-playbook.md")

      PHASES = {
        1 => "## 1. Plan",
        2 => "## 2. Exit the prior system",
        3 => "## 3. Migrate",
        4 => "## 4. Compliance",
        5 => "## 5. Train",
        6 => "## 6. Go-live readiness",
        7 => "## 7. First 90 days"
      }.freeze

      SWITCHING_PHASES = [ 2, 3 ].freeze
      EVERY_CLINIC_PHASES = [ 1, 4, 5, 6, 7 ].freeze

      ISSUE_URL = "https://github.com/lakeraven/lakeraven-ehr/issues/"
      ISSUE_LINK = %r{https://github\.com/lakeraven/lakeraven-ehr/issues/\d+}

      # issue number => phase whose checklist must link it as "Not built yet"
      UNBUILT_CAPABILITIES = {
        1336 => 3, # migration run
        915 => 6,  # downtime snapshot
        134 => 6,  # rollback
        1344 => 7, # post-go-live access review
        961 => 4   # BAA recorded
      }.freeze

      ANCHORS = {
        1 => [ "project owner", "clinical lead", "billing lead", "it contact", "super-user",
               "busy season", "year-end", "6 weeks", "4 to 6 weeks", "2 to 4 weeks" ],
        2 => [ "termination notice", "auto-renew", "in writing", "backup", "read-only" ],
        3 => [ "active patients", "inactive", "documents", "balance forward", "sandbox",
               "reconcile", "sample audit", "sign-off" ],
        4 => [ "baa", "access list", "audit trail", "in transit", "at rest" ],
        5 => [ "providers", "front desk", "clinical staff", "billing", "office manager", "it",
               "hours", "super-users", "first" ],
        6 => [ "logs in", "devices", "labs", "e-prescribing", "clearinghouse", "patient portal",
               "downtime drill", "go/no-go meeting", "25 to 40 percent" ],
        7 => [ "days 1-30", "days 31-60", "days 61-90", "issue log", "no customization",
               "permission audit", "template", "charge capture", "days in ar", "charting time",
               "no-show rate", "90-day report", "baseline" ]
      }.freeze

      READINESS_WINDOWS = [ "#### 7 days before", "#### 24 hours before", "#### Morning of go-live" ].freeze

      CHECKLIST_ITEM = /\A- \[ \] \S/
      TASK_ITEM = /\A\s*- \[[ xX]\] /

      # --- helpers ---------------------------------------------------------

      def assert_playbook_exists
        assert_predicate PLAYBOOK, :exist?, "docs/go-live-playbook.md does not exist (expected #{PLAYBOOK})"
      end

      def text
        @text ||= PLAYBOOK.exist? ? PLAYBOOK.read : ""
      end

      def lines
        @lines ||= text.lines.map(&:rstrip)
      end

      def h2_indexes
        lines.each_index.select { |i| lines[i].start_with?("## ") }
      end

      # Lines from the phase's ## heading (exclusive) to the next ## heading or EOF.
      def section(phase)
        start = lines.index(PHASES.fetch(phase))
        return [] unless start

        stop = h2_indexes.find { |i| i > start } || lines.length
        lines[(start + 1)...stop]
      end

      def checklist_index(phase)
        section(phase).index("### Checklist")
      end

      def checklist(phase)
        idx = checklist_index(phase)
        idx ? section(phase)[(idx + 1)..] : []
      end

      def checklist_items(phase)
        checklist(phase).grep(CHECKLIST_ITEM)
      end

      def line_starting(phase, prefix)
        section(phase).find { |l| l.start_with?(prefix) }
      end

      # Lines of a ### subsection inside a phase, up to the next #/##/### heading.
      def subsection(phase, heading)
        sec = section(phase)
        start = sec.index(heading)
        return [ nil, [] ] unless start

        stop = ((start + 1)...sec.length).find { |i| sec[i].match?(/\A\#{1,3} /) } || sec.length
        [ start, sec[(start + 1)...stop] ]
      end

      def phase_label(phase)
        PHASES.fetch(phase).delete_prefix("## ")
      end

      # --- 1. existence ----------------------------------------------------

      test "go-live playbook exists at docs/go-live-playbook.md" do
        assert_playbook_exists
      end

      # --- 2. phase headings -----------------------------------------------

      test "playbook has the seven numbered phase headings exactly once each, in order" do
        assert_playbook_exists
        PHASES.each do |n, heading|
          count = lines.count(heading)
          assert_equal 1, count, "phase #{n}: expected exactly one line `#{heading}`, found #{count}"
        end
        positions = PHASES.values.map { |h| lines.index(h) }
        assert_equal positions.sort, positions, "phases must appear in order 1..7, got positions #{positions.inspect}"
      end

      test "no other level-2 heading sits between phase 1 and phase 7" do
        assert_playbook_exists
        first = lines.index(PHASES[1])
        last = lines.index(PHASES[7])
        assert first && last, "phase 1 and phase 7 headings must both be present"
        intruders = h2_indexes.select { |i| i > first && i < last }.map { |i| lines[i] } - PHASES.values
        assert_empty intruders, "unexpected ## headings between phases: #{intruders.inspect}"
      end

      # --- 3. each phase ends with a checklist -----------------------------

      test "every phase section has a ### Checklist heading" do
        assert_playbook_exists
        PHASES.each_key do |n|
          assert checklist_index(n), "phase #{phase_label(n)}: missing `### Checklist` heading"
        end
      end

      test "every phase ends with its checklist: only unchecked items, #### subheadings and blanks after ### Checklist" do
        assert_playbook_exists
        PHASES.each_key do |n|
          assert checklist_index(n), "phase #{phase_label(n)}: missing `### Checklist` heading"
          stray = checklist(n).reject { |l| l.strip.empty? || l.match?(CHECKLIST_ITEM) || l.start_with?("#### ") }
          assert_empty stray,
                       "phase #{phase_label(n)}: checklist must end the phase and hold only `- [ ] ...` items " \
                       "and `####` subheadings; found: #{stray.inspect}"
          refute_empty checklist_items(n), "phase #{phase_label(n)}: checklist has no `- [ ]` items"
        end
      end

      # --- 4. applicability --------------------------------------------------

      test "switching phases (exit, migrate) are marked switching clinics only and not applicable to a new clinic" do
        assert_playbook_exists
        SWITCHING_PHASES.each do |n|
          line = line_starting(n, "**Applies to:**")
          assert line, "phase #{phase_label(n)}: missing a line starting `**Applies to:**`"
          assert_includes line, "switching clinics only", "phase #{phase_label(n)}: Applies to line must say `switching clinics only`"
          assert_match(/not applicable/i, line, "phase #{phase_label(n)}: Applies to line must say `not applicable` to a new clinic")
        end
      end

      test "every other phase applies to every clinic" do
        assert_playbook_exists
        EVERY_CLINIC_PHASES.each do |n|
          line = line_starting(n, "**Applies to:**")
          assert line, "phase #{phase_label(n)}: missing a line starting `**Applies to:**`"
          assert_includes line, "every clinic", "phase #{phase_label(n)}: Applies to line must say `every clinic`"
        end
      end

      # --- 5. dependencies ---------------------------------------------------

      test "every phase has a Depends on line" do
        assert_playbook_exists
        PHASES.each_key do |n|
          assert line_starting(n, "**Depends on:**"), "phase #{phase_label(n)}: missing a line starting `**Depends on:**`"
        end
      end

      test "no every-clinic phase depends on the exit or migrate phases" do
        assert_playbook_exists
        EVERY_CLINIC_PHASES.each do |n|
          line = line_starting(n, "**Depends on:**")
          assert line, "phase #{phase_label(n)}: missing a line starting `**Depends on:**`"
          refute_match(/exit/i, line, "phase #{phase_label(n)}: must not depend on Exit (phase 2): #{line}")
          refute_match(/migrat/i, line, "phase #{phase_label(n)}: must not depend on Migrate (phase 3): #{line}")
          refute_match(/phase\s*[23]\b/i, line, "phase #{phase_label(n)}: must not depend on phase 2 or 3: #{line}")
          refute_match(/(?<!\d)[23]\./, line, "phase #{phase_label(n)}: must not reference `2.` or `3.`: #{line}")
        end
      end

      test "every-clinic checklist items about the old system or migration are marked switching clinics only" do
        assert_playbook_exists
        EVERY_CLINIC_PHASES.each do |n|
          unmarked = checklist_items(n).select { |l| l.match?(/prior system|old system|migrat/i) }
                                       .reject { |l| l.include?("switching clinics only") }
          assert_empty unmarked,
                       "phase #{phase_label(n)}: items about the prior system or migration must say " \
                       "`switching clinics only`: #{unmarked.inspect}"
        end
      end

      # --- 6. product-dependent items -----------------------------------------

      test "every checklist item linking a lakeraven-ehr issue states Built or Not built yet" do
        assert_playbook_exists
        linked = lines.grep(TASK_ITEM).select { |l| l.match?(ISSUE_LINK) }
        refute_empty linked, "expected checklist items linking lakeraven-ehr issues by full URL"
        missing = linked.reject { |l| l.include?("Not built yet") || l.match?(/\bBuilt\b/) }
        assert_empty missing, "issue-linked items must say `Built` or `Not built yet`: #{missing.inspect}"
      end

      test "checklist items use full issue URLs, not bare #123 references" do
        assert_playbook_exists
        bare = lines.grep(TASK_ITEM).select { |l| l.gsub(ISSUE_LINK, "").match?(/(?<![\w\/&])#\d+\b/) }
        assert_empty bare, "checklist items must link issues as #{ISSUE_URL}<n>, not bare #<n>: #{bare.inspect}"
      end

      test "unbuilt capabilities are linked from their phase checklist and marked Not built yet" do
        assert_playbook_exists
        UNBUILT_CAPABILITIES.each do |issue, phase|
          link = /#{Regexp.escape(ISSUE_URL)}#{issue}(?!\d)/
          items = checklist_items(phase).select { |l| l.match?(link) }
          refute_empty items, "phase #{phase_label(phase)}: a checklist item must link #{ISSUE_URL}#{issue}"
          items.each do |item|
            assert_includes item, "Not built yet",
                            "phase #{phase_label(phase)}: item linking ##{issue} must say `Not built yet`: #{item}"
          end
        end
      end

      # --- 7. go/no-go ---------------------------------------------------------

      test "go-live readiness has go/no-go criteria before the checklist, signed off by project owner and clinical lead" do
        assert_playbook_exists
        start, body = subsection(6, "### Go/no-go criteria")
        assert start, "phase #{phase_label(6)}: missing `### Go/no-go criteria` subsection"
        assert checklist_index(6) && start < checklist_index(6),
               "phase #{phase_label(6)}: `### Go/no-go criteria` must come before `### Checklist`"
        signer = body.find { |l| l.start_with?("**Signed off by:**") }
        assert signer, "phase #{phase_label(6)}: go/no-go criteria need a line starting `**Signed off by:**`"
        assert_match(/project owner/i, signer, "phase #{phase_label(6)}: go/no-go sign-off must name the project owner")
        assert_match(/clinical lead/i, signer, "phase #{phase_label(6)}: go/no-go sign-off must name the clinical lead")
      end

      test "go-live readiness has rollback criteria before the checklist stating how long a rollback takes" do
        assert_playbook_exists
        start, body = subsection(6, "### Rollback criteria")
        assert start, "phase #{phase_label(6)}: missing `### Rollback criteria` subsection"
        assert checklist_index(6) && start < checklist_index(6),
               "phase #{phase_label(6)}: `### Rollback criteria` must come before `### Checklist`"
        assert body.any? { |l| l.match?(/\d+\s*(minutes|hours)/) },
               "phase #{phase_label(6)}: rollback criteria must state a rollback time like `4 hours` or `90 minutes`"
      end

      test "go-live readiness checklist runs 7 days, 24 hours and the morning of go-live, each with items" do
        assert_playbook_exists
        list = checklist(6)
        found = list.select { |l| l.start_with?("#### ") }
        assert_equal READINESS_WINDOWS, found & READINESS_WINDOWS,
                     "phase #{phase_label(6)}: checklist needs #{READINESS_WINDOWS.inspect} in order, found #{found.inspect}"
        READINESS_WINDOWS.each do |heading|
          idx = list.index(heading)
          next flunk("phase #{phase_label(6)}: missing `#{heading}`") unless idx

          stop = ((idx + 1)...list.length).find { |i| list[i].start_with?("#### ") } || list.length
          refute_empty list[(idx + 1)...stop].grep(CHECKLIST_ITEM),
                       "phase #{phase_label(6)}: `#{heading}` has no `- [ ]` items"
        end
      end

      # --- 8. content anchors -------------------------------------------------

      ANCHORS.each do |phase, anchors|
        test "phase #{phase} covers its required topics" do
          assert_playbook_exists
          body = section(phase).join("\n").downcase
          missing = anchors.reject { |a| body.include?(a) }
          assert_empty missing, "phase #{phase_label(phase)}: section is missing #{missing.inspect}"
        end
      end

      # --- 9. synthetic data only ---------------------------------------------

      test "playbook states its examples are synthetic" do
        assert_playbook_exists
        assert lines.any? { |l| l.match?(/synthetic/i) }, "playbook must state that examples use synthetic data"
      end

      test "playbook contains no SSN-, NPI-, phone- or email-shaped real identifiers" do
        assert_playbook_exists
        assert_no_match(/\d{3}-\d{2}-\d{4}/, text, "playbook contains an SSN-shaped number")
        assert_no_match(/\b\d{10}\b/, text, "playbook contains a 10-digit (NPI-shaped) number")

        phones = text.to_enum(:scan, /\(?\d{3}\)?[ .-](\d{3}-\d{4})/).map { Regexp.last_match }
        real_phones = phones.reject { |m| m[1].match?(/\A555-01\d\d\z/) }.map { |m| m[0] }
        assert_empty real_phones, "playbook contains non-fictional phone numbers (use 555-01xx): #{real_phones.inspect}"

        emails = text.scan(/[\w.+-]+@([\w-]+(?:\.[\w-]+)+)/).flatten
        real = emails.reject { |d| %w[example.org example.com example.net].include?(d.downcase) }
        assert_empty real, "playbook contains email domains other than example.org/.com/.net: #{real.inspect}"
      end
    end
  end
end
