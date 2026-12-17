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
        1344 => 7  # post-go-live access review
      }.freeze

      # Every lakeraven-ehr issue the playbook may cite. All are verified OPEN, so a block
      # linking one must carry its marker (see OPEN_DECISIONS) and never say `Built`. An issue
      # not listed here must not be cited.
      OPEN_ISSUES = [ 134, 175, 176, 225, 229, 405, 503, 531, 534, 560, 708, 906, 915, 961,
                      1218, 1262, 1263, 1264, 1265, 1266, 1267, 1268, 1273, 1274, 1275, 1336,
                      1344 ].freeze

      # Immunization registry build issues (all verified OPEN; builds, not decisions).
      IMMUNIZATION_ISSUES = (1262..1268).to_a.freeze

      HOW_TO_USE = "## How to use this playbook"
      OPEN_OWNER_DECISIONS = "### Open owner decisions"

      # Open issues that are a decision or a confirmation, not something to build. A block
      # linking one must say `Open decision` (it need not say `Not built yet`). A block linking
      # any other open issue must say `Not built yet`. A block linking both carries both.
      OPEN_DECISIONS = [ 961, 1218, 534 ].freeze
      OPEN_DECISION = "Open decision"
      NOT_BUILT = "Not built yet"

      ISSUE_NUMBER = %r{https://github\.com/lakeraven/lakeraven-ehr/issues/(\d+)}

      TRAINING_ROLES = [ "Providers", "Front desk", "Clinical staff", "Billing", "Office manager",
                         "IT", "Super-users" ].freeze

      PHONE = /(?:\+1[ .-]?)?\(?\d{3}\)?[ .-](\d{3})[ .-](\d{4})/

      ANCHORS = {
        1 => [ "project owner", "clinical lead", "billing lead", "it contact", "super-user",
               "busy season", "year-end", "6 weeks", "4 to 6 weeks", "2 to 4 weeks" ],
        2 => [ "termination notice", "auto-renew", "in writing", "backup", "read-only" ],
        3 => [ "active patients", "inactive", "documents", "balance forward", "sandbox",
               "reconcile", "sample audit", "sign-off" ],
        4 => [ "baa", "access list", "audit trail", "in transit", "at rest" ],
        5 => [ "providers", "front desk", "clinical staff", "billing", "office manager",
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

      Block = Struct.new(:kind, :text)

      LIST_START = /\A(- |\d+\. )/

      # Splits lines into blocks: a list item (`- ` or `N. ` plus indented continuation lines),
      # a paragraph (consecutive non-blank, non-heading, non-table lines) or a single table row.
      def blocks(source)
        source.each_with_object([]) do |line, out|
          prev = out.last
          if line.strip.empty? || line.start_with?("#")
            out << Block.new(:break, "")
          elsif line.start_with?("|")
            out << Block.new(:row, line)
          elsif line.match?(LIST_START)
            out << Block.new(:item, line)
          elsif line.match?(/\A\s/) && prev&.kind == :item
            prev.text += "\n#{line}"
          elsif prev&.kind == :para
            prev.text += "\n#{line}"
          else
            out << Block.new(:para, line)
          end
        end.reject { |b| b.kind == :break }
      end

      def issue_link(number)
        /#{Regexp.escape(ISSUE_URL)}#{number}(?!\d)/
      end

      def not_built?(block)
        block.text.include?("Not built yet")
      end

      # Open issues linked from the text, split into decisions and capabilities.
      def linked_open_issues(text)
        linked = OPEN_ISSUES.select { |n| text.match?(issue_link(n)) }
        [ linked & OPEN_DECISIONS, linked - OPEN_DECISIONS ]
      end

      # Markers the text is missing for the open issues it links, as `marker (for #n, ...)`.
      def missing_markers(text)
        decisions, capabilities = linked_open_issues(text)
        missing = []
        if decisions.any? && !text.include?(OPEN_DECISION)
          missing << "`#{OPEN_DECISION}` (for #{decisions.map { |n| "##{n}" }.join(', ')})"
        end
        if capabilities.any? && !text.include?(NOT_BUILT)
          missing << "`#{NOT_BUILT}` (for #{capabilities.map { |n| "##{n}" }.join(', ')})"
        end
        missing
      end

      # Items of a #### window in a phase checklist, up to the next #### heading.
      def window_items(phase, heading)
        list = checklist(phase)
        idx = list.index(heading)
        return [] unless idx

        stop = ((idx + 1)...list.length).find { |i| list[i].start_with?("#### ") } || list.length
        list[(idx + 1)...stop].grep(CHECKLIST_ITEM)
      end

      # Table rows of the back-planned timeline (everything before the phase 1 heading).
      def timeline_rows
        stop = lines.index(PHASES[1]) || lines.length
        lines[0...stop].select { |l| l.start_with?("|") }
      end

      def blocks_linking(source, numbers)
        blocks(source).select { |b| Array(numbers).any? { |n| b.text.match?(issue_link(n)) } }
      end

      # Asserts some block in the phase links one of the issues and says `Not built yet`.
      def assert_unbuilt_link(phase, numbers, what)
        linked = blocks_linking(section(phase), numbers)
        ok = linked.any? { |b| not_built?(b) }
        refs = Array(numbers).map { |n| "##{n}" }.join(" or ")
        assert ok, "phase #{phase_label(phase)}: #{what} must link #{refs} in a block saying `Not built yet`"
      end

      def assert_section_includes(phase, phrases)
        body = section(phase).join("\n").downcase
        missing = phrases.reject { |p| body.include?(p) }
        assert_empty missing, "phase #{phase_label(phase)}: section is missing #{missing.inspect}"
      end

      # Lines of the `## How to use this playbook` section, up to the phase 1 heading.
      def how_to_use_lines
        start = lines.index(HOW_TO_USE)
        stop = lines.index(PHASES[1]) || lines.length
        start ? lines[(start + 1)...stop] : []
      end

      # Lines of `### Open owner decisions` inside How to use, up to the next #/##/### heading.
      def open_owner_decisions
        sec = how_to_use_lines
        start = sec.index(OPEN_OWNER_DECISIONS)
        return [] unless start

        stop = ((start + 1)...sec.length).find { |i| sec[i].match?(/\A\#{1,3} /) } || sec.length
        sec[(start + 1)...stop]
      end

      # List items in Open owner decisions that say `Open decision`.
      def owner_decision_items
        blocks(open_owner_decisions).select { |b| b.kind == :item && b.text.include?(OPEN_DECISION) }
      end

      def go_no_go_items
        _, body = subsection(6, "### Go/no-go criteria")
        blocks(body).select { |b| b.kind == :item }
      end

      def block_matching?(source, *patterns)
        blocks(source).any? { |b| patterns.all? { |p| b.text.match?(p) } }
      end

      # The phase 3 cutover subsection (heading starting `### Cutover`).
      def cutover_lines
        heading = section(3).find { |l| l.start_with?("### Cutover") }
        heading ? subsection(3, heading).last : []
      end

      # Relative Markdown link targets: not http(s), not a bare #anchor, fragment stripped.
      def relative_link_targets
        text.scan(/\]\(([^)\s]+)\)/).flatten
            .reject { |t| t.match?(%r{\Ahttps?://}i) || t.start_with?("#") || t.start_with?("mailto:") }
            .map { |t| t.sub(/#.*\z/, "") }.uniq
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

      test "every checklist item linking a lakeraven-ehr issue states its marker: Open decision, Not built yet or Built" do
        assert_playbook_exists
        linked = lines.grep(TASK_ITEM).select { |l| l.match?(ISSUE_LINK) }
        refute_empty linked, "expected checklist items linking lakeraven-ehr issues by full URL"
        open, other = linked.partition { |l| linked_open_issues(l).flatten.any? }
        wrong = open.filter_map { |l| (m = missing_markers(l)).any? && "#{l} -- missing #{m.join(' and ')}" }
        assert_empty wrong,
                     "checklist items linking an open issue must say `#{OPEN_DECISION}` for a decision " \
                     "(#{OPEN_DECISIONS.map { |n| "##{n}" }.join(', ')}) and `#{NOT_BUILT}` for any other " \
                     "open issue; `Built` alone does not pass: #{wrong.inspect}"
        missing = other.reject { |l| l.include?(NOT_BUILT) || l.match?(/\bBuilt\b/) }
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

      test "every cited lakeraven-ehr issue is a verified open issue" do
        assert_playbook_exists
        cited = text.scan(ISSUE_NUMBER).flatten.map(&:to_i).uniq
        unknown = cited - OPEN_ISSUES
        assert_empty unknown, "playbook cites issues not in the verified OPEN_ISSUES list: #{unknown.inspect}"
      end

      test "every block linking an open issue carries its marker (Open decision or Not built yet) and never Built" do
        assert_playbook_exists
        linked = blocks_linking(lines, OPEN_ISSUES)
        refute_empty linked, "expected blocks linking open lakeraven-ehr issues"
        wrong = linked.filter_map { |b| (m = missing_markers(b.text)).any? && "#{b.text} -- missing #{m.join(' and ')}" }
        assert_empty wrong,
                     "blocks linking an open decision (#{OPEN_DECISIONS.map { |n| "##{n}" }.join(', ')}) must say " \
                     "`#{OPEN_DECISION}`; blocks linking any other open issue must say `#{NOT_BUILT}`; " \
                     "a block linking both must say both: #{wrong.inspect}"
        built = linked.select { |b| b.text.match?(/\bBuilt\b/) }.map(&:text)
        assert_empty built, "blocks linking an open issue (decision or not) must not say `Built`: #{built.inspect}"
      end

      # --- 6b. interfaces are product-dependent ---------------------------------

      test "go-live readiness marks e-prescribing, lab interface and patient portal Not built yet" do
        assert_playbook_exists
        assert_unbuilt_link(6, [ 405, 708 ], "e-prescribing")
        assert_unbuilt_link(6, 1275, "the lab interface")
        assert_unbuilt_link(6, 225, "the patient portal")
      end

      test "go-live readiness marks the clearinghouse Not built yet" do
        assert_playbook_exists
        ok = blocks(section(6)).any? { |b| b.text.match?(/clearinghouse/i) && not_built?(b) }
        assert ok, "phase #{phase_label(6)}: a block must mention the clearinghouse and say `Not built yet`"
      end

      test "go-live readiness names a fallback and never verifies an interface against a mock" do
        assert_playbook_exists
        assert_section_includes(6, [ "fallback", "mock" ])
      end

      test "go-live readiness has a block saying never to verify against a mock" do
        assert_playbook_exists
        ok = blocks(section(6)).any? { |b| b.text.match?(/never/i) && b.text.match?(/mock/i) }
        assert ok, "phase #{phase_label(6)}: mock rule: a block must say both `never` and `mock`"
      end

      test "go-live readiness gives a new clinic its own prescribing fallback" do
        assert_playbook_exists
        ok = blocks(section(6)).any? { |b| b.text.match?(/prescri/i) && b.text.match?(/new clinic/i) }
        assert ok, "phase #{phase_label(6)}: new clinic fallbacks: a block about prescribing must mention " \
                   "`new clinic` (a new clinic has no existing prescribing route)"
      end

      test "go-live readiness gives a new clinic its own billing fallback" do
        assert_playbook_exists
        ok = blocks(section(6)).any? { |b| b.text.match?(/billing|claims/i) && b.text.match?(/new clinic/i) }
        assert ok, "phase #{phase_label(6)}: new clinic fallbacks: a block about billing or claims must mention " \
                   "`new clinic` (a new clinic has no existing billing route)"
      end

      test "playbook covers Schedule II prescribing" do
        assert_playbook_exists
        assert_match(/\bschedule ii\b/i, text, "playbook: Schedule II rule: must mention `Schedule II`")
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
        refute_match(/alone|informed/i, signer,
                     "phase #{phase_label(6)}: go/no-go sign-off must not let one signer act alone or merely be informed")
      end

      test "go/no-go criteria make an unsigned migration a no-go for switching clinics only" do
        assert_playbook_exists
        _, body = subsection(6, "### Go/no-go criteria")
        items = blocks(body).select { |b| b.kind == :item && b.text.match?(/migration/i) }
        ok = items.any? { |b| b.text.match?(/switching clinics/i) && b.text.match?(/no-go/i) }
        assert ok, "phase #{phase_label(6)}: a go/no-go item about migration must say `switching clinics` and `no-go`"
      end

      test "go/no-go criteria make a missing Part 2 sign-off a no-go" do
        assert_playbook_exists
        _, body = subsection(6, "### Go/no-go criteria")
        ok = blocks(body).any? { |b| b.kind == :item && b.text.match?(/part 2/i) && b.text.include?("no-go") }
        assert ok, "phase #{phase_label(6)}: go/no-go criteria: an item about Part 2 must say `no-go`"
      end

      test "go/no-go criteria require every staff member trained" do
        assert_playbook_exists
        _, body = subsection(6, "### Go/no-go criteria")
        ok = blocks(body).any? { |b| b.kind == :item && b.text.match?(/trained/i) && b.text.match?(/every/i) }
        assert ok, "phase #{phase_label(6)}: go/no-go criteria: an item about training must say `every` " \
                   "(all staff trained, not only one super-user per role)"
      end

      test "go/no-go criteria make a missing second-factor decision a no-go" do
        assert_playbook_exists
        _, body = subsection(6, "### Go/no-go criteria")
        items = blocks(body).select { |b| b.kind == :item && b.text.match?(/second factor/i) }
        ok = items.any? { |b| b.text.match?(/no-go/i) }
        assert ok, "phase #{phase_label(6)}: a go/no-go item about the second factor must say `no-go`"
      end

      test "go/no-go criteria make an undrilled interface a no-go" do
        assert_playbook_exists
        _, body = subsection(6, "### Go/no-go criteria")
        items = blocks(body).select { |b| b.kind == :item && b.text.match?(/interface/i) }
        ok = items.any? { |b| b.text.include?("no-go") && b.text.match?(/drilled/i) }
        assert ok, "phase #{phase_label(6)}: go/no-go criteria: an item about interfaces must say `no-go` and `drilled`"
      end

      test "go/no-go criteria make the Part 2 fallback a separate, writable system" do
        assert_playbook_exists
        _, body = subsection(6, "### Go/no-go criteria")
        items = blocks(body).select { |b| b.kind == :item && b.text.match?(/part 2/i) }
        ok = items.any? { |b| b.text.match?(/separate/i) && b.text.match?(/writable/i) }
        assert ok, "phase #{phase_label(6)}: go/no-go criteria: the item about Part 2 must say `separate` and " \
                   "`writable` (the Part 2 fallback is not the prior EHR being retired)"
      end

      test "go-live readiness checks state controlled-substance e-prescribing mandates and waivers" do
        assert_playbook_exists
        ok = blocks(section(6)).any? do |b|
          b.text.match?(/controlled substance/i) && b.text.match?(/state/i) && b.text.match?(/waiver/i)
        end
        assert ok, "phase #{phase_label(6)}: a block about controlled substances must say `state` and `waiver` " \
                   "(state e-prescribing mandates are checked)"
      end

      test "go/no-go criteria make an unresolved controlled-substance route a no-go" do
        assert_playbook_exists
        _, body = subsection(6, "### Go/no-go criteria")
        items = blocks(body).select { |b| b.kind == :item && b.text.match?(/controlled substance/i) }
        ok = items.any? { |b| b.text.include?("no-go") }
        assert ok, "phase #{phase_label(6)}: go/no-go criteria: an item about controlled substances must say `no-go`"
      end

      test "go/no-go criteria require a signed-off final load for switching clinics" do
        assert_playbook_exists
        _, body = subsection(6, "### Go/no-go criteria")
        items = blocks(body).select { |b| b.kind == :item && b.text.match?(/final load/i) }
        ok = items.any? { |b| b.text.match?(/signed off/i) && b.text.match?(/switching clinics/i) }
        assert ok, "phase #{phase_label(6)}: go/no-go criteria: an item about the final load must say `signed off` " \
                   "and `switching clinics`"
      end

      test "rollback criteria define the window as G+90 days" do
        assert_playbook_exists
        _, body = subsection(6, "### Rollback criteria")
        assert_match(/G\+90 days/i, body.join("\n"),
                     "phase #{phase_label(6)}: rollback criteria must define the window rollback can be called in " \
                     "as `G+90 days`")
      end

      test "rollback criteria default a fired trigger to rollback unless both signers write a reason" do
        assert_playbook_exists
        _, body = subsection(6, "### Rollback criteria")
        assert_match(/written reason/i, body.join("\n"),
                     "phase #{phase_label(6)}: rollback criteria must say a fired trigger rolls back unless both " \
                     "signers record a `written reason` to continue")
      end

      test "go-live readiness day sheet carries allergies and medications" do
        assert_playbook_exists
        ok = blocks(section(6)).any? do |b|
          b.text.match?(/day sheet/i) && b.text.match?(/allerg/i) && b.text.match?(/medication/i)
        end
        assert ok, "phase #{phase_label(6)}: a block about the `day sheet` must mention `allerg` and `medication`"
      end

      test "migrate freeze recovery covers any no-go after the freeze starts" do
        assert_playbook_exists
        assert_section_includes(3, [ "any no-go" ])
      end

      test "compliance covers third-party billing service BAAs and the risk analysis" do
        assert_playbook_exists
        assert_section_includes(4, [ "billing service", "risk analysis" ])
      end

      test "exit obtains a written extension when the last safe notice date is too early" do
        assert_playbook_exists
        ok = blocks(section(2)).any? { |b| b.text.match?(/last safe/i) && b.text.match?(/extension/i) }
        assert ok, "phase #{phase_label(2)}: a block mentioning the `last safe` notice date must say `extension` " \
                   "(obtained in writing before G is fixed)"
      end

      test "a new G re-checks the termination effective date" do
        assert_playbook_exists
        ok = blocks(lines).any? { |b| b.text.match?(/\bnew g\b/i) && b.text.match?(/effective date/i) }
        assert ok, "playbook: a block mentioning a `new G` must also mention the `effective date`"
      end

      test "downtime drill runs on paper while the snapshot is not built" do
        assert_playbook_exists
        linked = blocks_linking(section(6), 915)
        refute_empty linked, "phase #{phase_label(6)}: the downtime drill must link ##{915}"
        missing = linked.reject { |b| b.text.match?(/paper/i) }.map(&:text)
        assert_empty missing, "phase #{phase_label(6)}: every block linking #915 must say `paper`: #{missing.inspect}"
      end

      test "rollback criteria fall back to paper and claim no in-product rollback" do
        assert_playbook_exists
        _, body = subsection(6, "### Rollback criteria")
        bs = blocks(body)
        assert bs.any? { |b| b.text.match?(issue_link(134)) && not_built?(b) },
               "phase #{phase_label(6)}: rollback criteria must link #134 in a block saying `Not built yet`"
        assert_match(/paper/i, body.join("\n"), "phase #{phase_label(6)}: rollback criteria must name paper as a fallback")
        claims = bs.reject { |b| not_built?(b) }.select { |b| b.text.match?(/in-product rollback|within minutes/i) }
        assert_empty claims.map(&:text),
                     "phase #{phase_label(6)}: rollback criteria must not promise `in-product rollback` or " \
                     "`within minutes` outside a `Not built yet` block"
      end

      test "rollback criteria let a patient-safety trigger apply at any time" do
        assert_playbook_exists
        _, body = subsection(6, "### Rollback criteria")
        joined = body.join("\n").downcase
        missing = [ "patient-safety", "at any time" ].reject { |p| joined.include?(p) }
        assert_empty missing, "phase #{phase_label(6)}: rollback criteria are missing #{missing.inspect}"
      end

      test "rollback criteria name no clock time and no next morning" do
        assert_playbook_exists
        _, body = subsection(6, "### Rollback criteria")
        clocks = body.grep(/\b\d{1,2}:\d{2}\b/)
        assert_empty clocks, "phase #{phase_label(6)}: rollback criteria must not name a clock time: #{clocks.inspect}"
        mornings = body.grep(/next morning/i)
        assert_empty mornings, "phase #{phase_label(6)}: rollback criteria must not say `next morning`: #{mornings.inspect}"
      end

      test "rollback criteria still apply after the overlap ends" do
        assert_playbook_exists
        _, body = subsection(6, "### Rollback criteria")
        assert_match(/after the overlap/i, body.join("\n"),
                     "phase #{phase_label(6)}: rollback criteria must say the rule applies `after the overlap`")
      end

      test "rollback criteria let either signer call a patient-safety rollback alone" do
        assert_playbook_exists
        _, body = subsection(6, "### Rollback criteria")
        ok = blocks(body).any? { |b| b.text.match?(/patient-safety/i) && b.text.match?(/either/i) }
        assert ok, "phase #{phase_label(6)}: rollback criteria: a block about the patient-safety trigger must say " \
                   "`either` (either signer may call it alone)"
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

      # --- 7b. fail-closed and timing rules ------------------------------------

      test "migrate fails closed: not ready for cutover, with a final load and data freeze" do
        assert_playbook_exists
        assert_section_includes(3, [ "not ready for cutover", "final load", "data freeze" ])
      end

      test "migrate depends on compliance, and exit depends on plan" do
        assert_playbook_exists
        line = line_starting(3, "**Depends on:**").to_s
        assert_includes line, "4. Compliance", "phase #{phase_label(3)}: must depend on `4. Compliance` (BAA first): #{line}"
        line = line_starting(2, "**Depends on:**").to_s
        assert_includes line, "1. Plan", "phase #{phase_label(2)}: must depend on `1. Plan`: #{line}"
      end

      test "back-planned timeline has a final load row" do
        assert_playbook_exists
        assert timeline_rows.any? { |r| r.match?(/final load/i) },
               "back-planned timeline (before #{PHASES[1]}): needs a row mentioning `final load`"
      end

      test "back-planned timeline sends the termination notice only after the migration run exists" do
        assert_playbook_exists
        early = timeline_rows.select { |r| r.match?(/termination notice/i) }
                             .reject { |r| r.include?("only after the migration run exists") }
        assert_empty early,
                     "back-planned timeline (before #{PHASES[1]}): termination timing: every row mentioning the " \
                     "termination notice must say `only after the migration run exists`: #{early.inspect}"
      end

      test "go-live readiness runs the final load 24 hours before, for switching clinics only, not 7 days before" do
        assert_playbook_exists
        early = window_items(6, "#### 7 days before").grep(/final load/i)
        assert_empty early,
                     "phase #{phase_label(6)}: final-load timing: no `#### 7 days before` item may mention the " \
                     "final load: #{early.inspect}"
        late = window_items(6, "#### 24 hours before").grep(/final load/i)
        assert late.any? { |l| l.include?("switching clinics only") },
               "phase #{phase_label(6)}: final-load timing: a `#### 24 hours before` item must mention the final " \
               "load and say `switching clinics only`: #{late.inspect}"
      end

      test "compliance covers 42 CFR Part 2, subcontractors and unbuilt SUD labelling" do
        assert_playbook_exists
        assert_section_includes(4, [ "42 cfr part 2", "subcontractor" ])
        assert_unbuilt_link(4, 906, "SUD labelling")
      end

      test "a new clinic's baseline is its own first four weeks, never a borrowed figure" do
        assert_playbook_exists
        assert_section_includes(1, [ "new clinic", "first four weeks" ])
        refute_match(/borrow/i, text, "playbook must not suggest a borrowed baseline figure")
      end

      test "plan checklist checks the prior contract's notice period" do
        assert_playbook_exists
        assert checklist_items(1).any? { |l| l.match?(/notice period/i) },
               "phase #{phase_label(1)}: a checklist item must check the `notice period` before G is fixed"
      end

      test "exit sets the termination effective date after the overlap" do
        assert_playbook_exists
        assert_section_includes(2, [ "effective date", "after the overlap" ])
      end

      test "training table has a row for every role group" do
        assert_playbook_exists
        firsts = section(5).select { |l| l.start_with?("| ") }.map { |l| l.split("|")[1].to_s.strip.downcase }
        missing = TRAINING_ROLES.reject { |r| firsts.any? { |c| c.start_with?(r.downcase) } }
        assert_empty missing, "phase #{phase_label(5)}: training table is missing rows for #{missing.inspect}"
      end

      # --- 7c. round 5 contract additions --------------------------------------

      # 1. Records charted between G and a rollback.
      # Amended for the owner's no-sign-in decision: after a rollback there is no new charting and no sign-in,
      # not read-only lookups.
      test "rollback criteria allow no new charting and no sign-in to Lakeraven EHR after a rollback" do
        assert_playbook_exists
        ok = block_matching?(rollback_body, /Lakeraven EHR/, /no new charting/i, /no one signs in|nobody signs in/i)
        assert ok, "phase #{phase_label(6)}: owner decision, no sign-in after a rollback: a rollback criteria block " \
                   "must say that after a rollback there is `no new charting` and `no one signs in` to Lakeraven EHR"
        lookups = blocks(rollback_body).select { |b| b.text.match?(/read-only for lookups/i) }.map(&:text)
        assert_empty lookups, "phase #{phase_label(6)}: owner decision, no sign-in after a rollback: rollback " \
                              "criteria must not aim for Lakeraven EHR `read-only for lookups` until " \
                              "lakeraven-ehr#134 provides the write block: #{lookups.inspect}"
      end

      # Amended for the owner's no-sign-in decision: what was charted since G is reached through the nightly
      # paper copies, not read-only Lakeraven EHR.
      test "rollback criteria reach what was charted since G through the nightly paper copies" do
        assert_playbook_exists
        ok = blocks(rollback_body).any? do |b|
          sentences(b.text).any? { |s| s.match?(/since G\b/) && s.match?(/nightly/i) && !s.match?(/read-only/i) }
        end
        assert ok, "phase #{phase_label(6)}: owner decision, no sign-in after a rollback: a rollback criteria " \
                   "sentence must say clinicians reach what was charted `since G` through the `nightly` paper " \
                   "copies, not through `read-only` Lakeraven EHR"
      end

      # Amended for the owner's no-sign-in decision: the written pre-go-live confirmation covers the rollback
      # write block, not read-only access.
      test "rollback criteria require the Lakeraven team to confirm the rollback write block in writing before go-live" do
        assert_playbook_exists
        ok = block_matching?(rollback_body, /write block/i, /Lakeraven team/, /in writing/i, /before go-live/i)
        assert ok, "phase #{phase_label(6)}: owner decision, no sign-in after a rollback: a rollback criteria block " \
                   "must say the `Lakeraven team` confirms the rollback `write block` `in writing` `before go-live`"
      end

      # Amended for the owner's no-sign-in decision: nobody signs in after a rollback, so the contact rule now
      # covers a nightly copy that is missing or cannot be read.
      test "rollback criteria escalate a missing or unreadable nightly copy to the IT contact and the Lakeraven team" do
        assert_playbook_exists
        ok = blocks(rollback_body).any? do |b|
          b.text.match?(/unknown/i) && sentences(b.text).any? do |s|
            s.match?(/nightly/i) && s.match?(/missing|cannot be read|unreadable/i) && s.match?(/IT contact/) &&
              s.match?(/Lakeraven team/)
          end
        end
        assert ok, "phase #{phase_label(6)}: owner decision, no sign-in after a rollback: a rollback criteria block " \
                   "must say, in one sentence, that a `nightly` copy that is `missing` or `cannot be read` is " \
                   "escalated to the `IT contact` and the `Lakeraven team`, and that the data is treated as `unknown`"
      end

      test "go/no-go criteria make a missing written confirmation of read-only access after rollback a no-go" do
        assert_playbook_exists
        ok = go_no_go_items.any? do |b|
          b.text.match?(/read-only|lookups/i) && b.text.match?(/rollback/i) && b.text.include?("no-go") &&
            b.text.match?(/in writing|written/i)
        end
        assert ok, "phase #{phase_label(6)}: go/no-go read-only rule: an item must mention `read-only` (or `lookups`), " \
                   "`rollback`, written confirmation and `no-go`"
      end

      # 2. Evening copy when Lakeraven EHR is unreachable.
      test "downtime drill uses the previous night's copy when the evening copy cannot be made" do
        assert_playbook_exists
        _, body = subsection(6, "### Downtime drill")
        ok = block_matching?(body, /previous night/i, /cannot be made|can(?:not|'t) be (?:printed|copied)/i)
        assert ok, "phase #{phase_label(6)}: evening copy fallback: the downtime drill must say to use the " \
                   "`previous night`'s copy when the evening copy `cannot be made`"
      end

      test "downtime drill treats missing data as unknown and confirms allergies with the patient" do
        assert_playbook_exists
        _, body = subsection(6, "### Downtime drill")
        ok = block_matching?(body, /\bunknown\b/i, /allerg/i, /confirm/i, /patient/i)
        assert ok, "phase #{phase_label(6)}: missing data rule: a downtime drill block must say anything missing is " \
                   "`unknown` and allergies are asked and `confirm`ed with the patient, never assumed to be none"
      end

      # 3. Printed PHI handling.
      test "downtime drill keeps the nightly paper copies locked and shreds them" do
        assert_playbook_exists
        _, body = subsection(6, "### Downtime drill")
        joined = body.join("\n").downcase
        missing = [ "locked", "shred" ].reject { |p| joined.include?(p) }
        assert_empty missing, "phase #{phase_label(6)}: printed PHI handling: the downtime drill must say where the " \
                              "nightly paper copies are kept and how they are disposed of; missing #{missing.inspect}"
      end

      # 4. E-prescribing mode check.
      test "interfaces and fallbacks require a production check of the not-configured e-prescribing mode" do
        assert_playbook_exists
        _, body = subsection(6, "### Interfaces and fallbacks")
        ok = block_matching?(body, /production/i, /not-configured/i, /mock/i, /synthetic patient/i, /not sent/i,
                             /transmitted/i)
        assert ok, "phase #{phase_label(6)}: e-prescribing mode check: an interfaces block must say the `production` " \
                   "server runs the `not-configured` mode, not the `mock` adapter, and a signed test order on a " \
                   "`synthetic patient` shows `not sent` (`transmitted` is a no-go)"
      end

      test "go/no-go criteria make a transmitted e-prescribing test order a no-go" do
        assert_playbook_exists
        ok = go_no_go_items.any? do |b|
          b.text.match?(/transmitted/i) && b.text.match?(/not-configured|not sent/i) && b.text.include?("no-go")
        end
        assert ok, "phase #{phase_label(6)}: e-prescribing mode check: a go/no-go item must say a test order showing " \
                   "`transmitted` is a `no-go` (the server must run the `not-configured` mode, order `not sent`)"
      end

      test "7 days before checklist checks the e-prescribing mode shows not sent" do
        assert_playbook_exists
        ok = window_items(6, "#### 7 days before").any? do |l|
          l.match?(/not-configured/i) && l.match?(/not sent/i) && l.match?(/mock/i)
        end
        assert ok, "phase #{phase_label(6)}: e-prescribing mode check: a `#### 7 days before` item must check the " \
                   "`not-configured` mode (not the `mock` adapter) with a test order showing `not sent`"
      end

      # 5. Immunization registry as a fifth interface.
      test "interfaces and fallbacks list the immunization registry Not built yet, linking #1262 through #1268" do
        assert_playbook_exists
        _, body = subsection(6, "### Interfaces and fallbacks")
        registry = blocks(body).select { |b| b.text.match?(/immunization registry/i) }
        refute_empty registry, "phase #{phase_label(6)}: interfaces must list an `immunization registry` interface"
        ok = registry.any? { |b| not_built?(b) && IMMUNIZATION_ISSUES.all? { |n| b.text.match?(issue_link(n)) } }
        assert ok, "phase #{phase_label(6)}: the immunization registry interface block must say `Not built yet` and " \
                   "link #{IMMUNIZATION_ISSUES.map { |n| "##{n}" }.join(', ')}"
      end

      test "playbook no longer says four interfaces" do
        assert_playbook_exists
        stale = lines.grep(/four interfaces/i)
        assert_empty stale, "playbook: interface count: there are five interfaces, so `four interfaces` must not " \
                            "appear: #{stale.inspect}"
      end

      test "7 days before checklist covers the immunization registry with a live test or a drilled fallback" do
        assert_playbook_exists
        ok = window_items(6, "#### 7 days before").any? do |l|
          l.match?(/immunization registry/i) && l.match?(/live test/i) && l.match?(/drilled/i) &&
            l.include?(NOT_BUILT) && IMMUNIZATION_ISSUES.any? { |n| l.match?(issue_link(n)) }
        end
        assert ok, "phase #{phase_label(6)}: a `#### 7 days before` item must cover the `immunization registry` with a " \
                   "`live test` or a `drilled` fallback, link one of #1262..#1268 and say `Not built yet`"
      end

      # 6. Open owner decisions.
      test "how to use has an Open owner decisions level-3 subsection before phase 1" do
        assert_playbook_exists
        assert_includes how_to_use_lines, OPEN_OWNER_DECISIONS,
                        "playbook: `#{OPEN_OWNER_DECISIONS}` must sit under `#{HOW_TO_USE}`, before `#{PHASES[1]}`"
        h2 = lines.grep(/\A## Open owner decisions/i)
        assert_empty h2, "playbook: open owner decisions must not be a level-2 heading: #{h2.inspect}"
      end

      test "open owner decisions name exactly three Open decision items" do
        assert_playbook_exists
        assert_equal 3, owner_decision_items.size,
                     "playbook: `#{OPEN_OWNER_DECISIONS}` must hold exactly three list items saying " \
                     "`#{OPEN_DECISION}`, found #{owner_decision_items.map(&:text).inspect}"
      end

      test "open owner decisions cover 42 CFR Part 2 with #906, #560 and #534 and both markers" do
        assert_playbook_exists
        item = owner_decision_items.find { |b| b.text.match?(/part 2/i) }
        assert item, "playbook: open owner decisions must have a `#{OPEN_DECISION}` item for 42 CFR Part 2 handling"
        missing = [ 906, 560, 534 ].reject { |n| item.text.match?(issue_link(n)) }
        assert_empty missing, "playbook: the Part 2 open decision must link #906, #560 and #534; missing #{missing.inspect}"
        assert_includes item.text, NOT_BUILT, "playbook: the Part 2 open decision must also say `#{NOT_BUILT}`"
      end

      test "open owner decisions cover the scope of the state e-prescribing mandate" do
        assert_playbook_exists
        ok = owner_decision_items.any? do |b|
          b.text.match?(/state/i) && b.text.match?(/mandate/i) && b.text.match?(/e-prescrib|electronic prescrib/i)
        end
        assert ok, "playbook: open owner decisions must have a `#{OPEN_DECISION}` item for the scope of the state " \
                   "e-prescribing mandate"
      end

      test "open owner decisions cover the immunization registry interface" do
        assert_playbook_exists
        ok = owner_decision_items.any? { |b| b.text.match?(/immunization registry/i) }
        assert ok, "playbook: open owner decisions must have a `#{OPEN_DECISION}` item for the immunization registry"
      end

      test "every open owner decision defaults to do not go live" do
        assert_playbook_exists
        items = owner_decision_items
        refute_empty items, "playbook: `#{OPEN_OWNER_DECISIONS}` has no `#{OPEN_DECISION}` items"
        open = items.reject { |b| b.text.match?(/do not go live/i) }.map(&:text)
        assert_empty open, "playbook: every open owner decision must default to `do not go live` with that " \
                           "capability until decided: #{open.inspect}"
      end

      # 7. State mandate for all prescriptions.
      test "interfaces and fallbacks say a state may mandate e-prescribing for all prescriptions" do
        assert_playbook_exists
        _, body = subsection(6, "### Interfaces and fallbacks")
        ok = block_matching?(body, /all prescriptions/i, /waiver/i, /no-go/)
        assert ok, "phase #{phase_label(6)}: state mandate scope: an interfaces block must say a state may require " \
                   "e-prescribing for `all prescriptions` and a paper fallback without a `waiver` is a `no-go`"
      end

      test "go/no-go criteria make a paper fallback the all-prescriptions mandate forbids a no-go" do
        assert_playbook_exists
        ok = go_no_go_items.any? { |b| b.text.match?(/all prescriptions/i) && b.text.include?("no-go") }
        assert ok, "phase #{phase_label(6)}: state mandate scope: a go/no-go item must mention `all prescriptions` " \
                   "and say `no-go`"
      end

      # 8. Part 2 daily routing.
      test "compliance keeps Part 2 services off Lakeraven EHR's schedule and chart" do
        assert_playbook_exists
        ok = block_matching?(section(4), /part 2/i, /not\s+(?:be\s+)?scheduled\s+or\s+charted/i, /separate/i,
                             /record system/i)
        assert ok, "phase #{phase_label(4)}: Part 2 routing: a block must say Part 2 program services are " \
                   "`not scheduled or charted` in Lakeraven EHR but on the `separate` Part 2 `record system`"
      end

      # 9. Outside Part 2 material in migrated documents.
      test "migrate screens migrated documents for outside Part 2 material with a redisclosure notice" do
        assert_playbook_exists
        ok = block_matching?(section(3), /screen/i, /document/i, /outside/i, /redisclosure/i)
        assert ok, "phase #{phase_label(3)}: outside Part 2 material: a block must say the clinical lead `screen`s " \
                   "migrated `document`s for `outside` material carrying a `redisclosure` notice"
      end

      test "migrate checklist covers screening documents for outside Part 2 material" do
        assert_playbook_exists
        ok = checklist_items(3).any? { |l| l.match?(/screen/i) && l.match?(/document/i) && l.match?(/redisclosure|part 2/i) }
        assert ok, "phase #{phase_label(3)}: a checklist item must cover `screen`ing migrated `document`s for outside " \
                   "Part 2 material"
      end

      # 10. Training span.
      test "plan states training spans G-8 to G-1 week, 7 weeks" do
        assert_playbook_exists
        ok = block_matching?(section(1), /G-8 to G-1 week/i, /\b7 weeks\b/i)
        assert ok, "phase #{phase_label(1)}: training span: a block must say training as a whole runs " \
                   "`G-8 to G-1 week` (`7 weeks`)"
      end

      # 11. CHAP training row.
      test "training table has a community health aides row" do
        assert_playbook_exists
        row = section(5).find { |l| l.start_with?("| Community health aides") }
        assert row, "phase #{phase_label(5)}: training table needs a row starting `| Community health aides`"
        assert_match(/CHAP/, row, "phase #{phase_label(5)}: the community health aides row must say CHAP clinics only")
      end

      # 12. Prior vendor return or destroy.
      test "exit requires written confirmation that the prior vendor returned or destroyed the clinic's PHI" do
        assert_playbook_exists
        ok = block_matching?(section(2), /returned or destroyed|return or destroy/i, /PHI/, /in writing|written/i)
        assert ok, "phase #{phase_label(2)}: prior vendor PHI: a block must require written confirmation that the " \
                   "prior vendor `returned or destroyed` the clinic's `PHI`"
      end

      test "exit or first 90 days checklist covers the prior vendor's return or destruction of PHI" do
        assert_playbook_exists
        items = (checklist_items(2) + checklist_items(7)).select { |l| l.match?(/return(?:ed)? or destroy(?:ed)?/i) }
        ok = items.any? { |l| l.include?("switching clinics only") }
        assert ok, "phase #{phase_label(2)} or #{phase_label(7)}: a checklist item must cover the prior vendor's " \
                   "`returned or destroyed` PHI and say `switching clinics only`"
      end

      # 13. Payer enrollment for a new clinic.
      test "plan or readiness checklist requires a new clinic to be enrolled with its payers" do
        assert_playbook_exists
        ok = (checklist_items(1) + checklist_items(6)).any? do |l|
          l.match?(/new clinic/i) && l.match?(/payer/i) && l.match?(/enroll/i)
        end
        assert ok, "phase #{phase_label(1)} or #{phase_label(6)}: a checklist item must require a `new clinic` to be " \
                   "`enroll`ed with its `payer`s before G (or claims held until enrollment)"
      end

      # 14. Final load window end.
      test "migrate cutover finishes the final load by the go/no-go meeting at G-24 hours" do
        assert_playbook_exists
        body = cutover_lines
        refute_empty body, "phase #{phase_label(3)}: missing a `### Cutover` subsection"
        ok = block_matching?(body, /final load/i, /G-24 hours/)
        assert ok, "phase #{phase_label(3)}: final load window: the cutover text must say the final load finishes by " \
                   "the go/no-go meeting at `G-24 hours`"
      end

      # 15. Relative links resolve.
      test "every relative Markdown link resolves to an existing file under docs/" do
        assert_playbook_exists
        docs = PLAYBOOK.dirname
        broken = relative_link_targets.reject { |t| docs.join(t).exist? }
        assert_empty broken, "playbook: relative links must resolve relative to docs/: #{broken.inspect}"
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

        phones = text.to_enum(:scan, PHONE).map { Regexp.last_match }
        real_phones = phones.reject { |m| m[1] == "555" && m[2].match?(/\A01\d\d\z/) }.map { |m| m[0] }
        assert_empty real_phones, "playbook contains non-fictional phone numbers (use 555-01xx): #{real_phones.inspect}"

        emails = text.scan(/[\w.+-]+@([\w-]+(?:\.[\w-]+)+)/).flatten
        real = emails.reject { |d| %w[example.org example.com example.net].include?(d.downcase) }
        assert_empty real, "playbook contains email domains other than example.org/.com/.net: #{real.inspect}"
      end

      # --- 7f. owner continue: five closing changes ---

      WRITE_SURFACES = {
        "scheduling" => /schedul/i,
        "registration" => /registration/i,
        "demographics" => /demographic/i,
        "consents" => /consent/i,
        "orders" => /order/i,
        "notes" => /note/i,
        "allergies" => /allerg/i,
        "immunizations" => /immuniz/i,
        "C-CDA import" => /C-CDA/i,
        "SMART apps or API clients" => /API|SMART/,
        "screenings" => /screening/i,
        "chief complaints" => /chief complaint/i,
        "allergy reviews" => /allergy review/i,
        "referrals" => /referral/i,
        "notifications" => /notification/i,
        "measure import" => /measure import|Measure\/\$import/i
      }.freeze

      NOTHING_FOUND = /finding nothing|nothing found|finds nothing/i

      def rollback_body
        subsection(6, "### Rollback criteria").last
      end

      # 1. Rollback write block.
      test "rollback criteria end open sessions before the write block is confirmed" do
        assert_playbook_exists
        ok = block_matching?(rollback_body, /open sessions?/i, /\bend(?:ed|s)?\b/i, /before/i, /confirm/i)
        assert ok, "phase #{phase_label(6)}: rollback write block: a rollback criteria block must say `open sessions` " \
                   "are `ended` `before` the write block is `confirmed` (keys are copied into a session at " \
                   "sign-on, so removing keys does not stop a session already open)"
      end

      test "rollback criteria write-block step names every write surface" do
        assert_playbook_exists
        best = blocks(rollback_body).map do |b|
          [ b, WRITE_SURFACES.reject { |_, p| b.text.match?(p) }.keys ]
        end.min_by { |_, missing| missing.length }
        missing = best ? best.last : WRITE_SURFACES.keys
        assert_empty missing, "phase #{phase_label(6)}: rollback write block: one rollback criteria block (the " \
                              "write-block step) must name every write path; the closest block is missing " \
                              "#{missing.inspect}"
      end

      test "rollback criteria make an unconfirmed write path no rollback sign-off" do
        assert_playbook_exists
        ok = block_matching?(rollback_body, /cannot (?:be )?confirm/i, /no rollback sign-off/i)
        assert ok, "phase #{phase_label(6)}: rollback write block: a rollback criteria block must say a write path " \
                   "the team `cannot confirm` blocked means `no rollback sign-off`"
      end

      # 2. Post-rollback entry check.
      test "rollback criteria treat finding nothing after the rollback as cannot confirm, passing only on a reconciled positive count" do
        assert_playbook_exists
        ok = block_matching?(rollback_body, /after the rollback/i, NOTHING_FOUND, /cannot confirm/i,
                             /positive count/i, /reconcil/i, /source/i)
        assert ok, "phase #{phase_label(6)}: post-rollback entry check: a rollback criteria block must say that " \
                   "`finding nothing` `after the rollback` means `cannot confirm`, and the check passes only on a " \
                   "`positive count` `reconciled` against the `source`"
      end

      test "go-live readiness never says finding nothing means nothing was entered" do
        assert_playbook_exists
        bad = blocks(section(6)).select do |b|
          b.text.match?(NOTHING_FOUND) && b.text.match?(/means nothing (?:was )?entered/i)
        end.map(&:text)
        assert_empty bad, "phase #{phase_label(6)}: post-rollback entry check: finding nothing must not be read as " \
                          "`nothing entered`: #{bad.inspect}"
        assert block_matching?(rollback_body, NOTHING_FOUND, /cannot confirm/i),
               "phase #{phase_label(6)}: post-rollback entry check: a rollback criteria block must say `finding " \
               "nothing` means `cannot confirm`, not `nothing entered`"
      end

      # 3. Owner-decision defaults.
      test "every open owner decision defaults to no-go" do
        assert_playbook_exists
        items = owner_decision_items
        refute_empty items, "playbook: `#{OPEN_OWNER_DECISIONS}` has no `#{OPEN_DECISION}` items"
        open = items.reject { |b| b.text.include?("no-go") }.map(&:text)
        assert_empty open, "playbook: owner-decision defaults: every open owner decision must default to `no-go`, " \
                           "agreeing with the go/no-go rule: #{open.inspect}"
      end

      test "open owner decisions say an unanswered owner decision blocks go-live" do
        assert_playbook_exists
        ok = block_matching?(open_owner_decisions, /unanswered/i, /blocks go-live/i)
        assert ok, "playbook: owner-decision defaults: `#{OPEN_OWNER_DECISIONS}` must have a block saying an " \
                   "`unanswered` owner decision `blocks go-live`"
      end

      test "go/no-go criteria make an unanswered owner decision a no-go" do
        assert_playbook_exists
        ok = go_no_go_items.any? do |b|
          b.text.match?(/unanswered/i) && b.text.match?(/owner decision/i) && b.text.include?("no-go")
        end
        assert ok, "phase #{phase_label(6)}: owner-decision defaults: a go/no-go item must say an `unanswered` " \
                   "`owner decision` is a `no-go`"
      end

      test "no checklist item lets an owner-decision default hold and no go/no-go item goes live without the capability" do
        assert_playbook_exists
        holds = checklist_items(6).grep(/default holds/i)
        assert_empty holds, "phase #{phase_label(6)}: owner-decision defaults: the checklist must not let an " \
                            "unanswered owner decision pass because its `default holds` (it is a no-go): " \
                            "#{holds.inspect}"
        not_offered = go_no_go_items.select { |b| b.text.match?(/not offered at go-live/i) }.map(&:text)
        assert_empty not_offered, "phase #{phase_label(6)}: owner-decision defaults: a go/no-go item must not say " \
                                  "an undecided capability is simply `not offered at go-live` (it is a no-go): " \
                                  "#{not_offered.inspect}"
      end

      # 4. Nightly copies after a rollback.
      test "rollback criteria pause or re-point the nightly copies with a recorded check" do
        assert_playbook_exists
        ok = block_matching?(rollback_body, /nightly (?:paper )?cop/i, /pause/i, /re-point/i, /check|confirm/i,
                             /recorded|logged|signed/i)
        assert ok, "phase #{phase_label(6)}: nightly copies after a rollback: a rollback criteria block must add a " \
                   "step that `pauses` or `re-points` the `nightly copies`, with a `check` that it was done, " \
                   "`recorded`"
      end

      test "first 90 days nightly paper copies item accounts for a rollback" do
        assert_playbook_exists
        items = checklist_items(7).grep(/nightly paper copies/i)
        refute_empty items, "phase #{phase_label(7)}: checklist has no item about `nightly paper copies`"
        bad = items.grep_v(/rollback/i)
        assert_empty bad, "phase #{phase_label(7)}: nightly copies after a rollback: the `nightly paper copies` " \
                          "checklist item must mention `rollback`, so keeping them to G+90 days does not " \
                          "contradict a rollback pause: #{bad.inspect}"
      end

      # 5. Public-health reporting.
      test "go/no-go criteria make unconfirmed public-health reporting a no-go" do
        assert_playbook_exists
        ok = go_no_go_items.any? do |b|
          b.text.match?(/public.health/i) && b.text.match?(/report/i) && b.text.match?(/not confirmed/i) &&
            b.text.include?("no-go")
        end
        assert ok, "phase #{phase_label(6)}: public-health reporting: a go/no-go item must say `public-health` " \
                   "`reporting` `not confirmed` is a `no-go`"
      end

      test "7 days or 24 hours before checklist confirms public-health reporting" do
        assert_playbook_exists
        items = window_items(6, "#### 7 days before") + window_items(6, "#### 24 hours before")
        ok = items.any? { |l| l.match?(/public.health/i) && l.match?(/confirm/i) }
        assert ok, "phase #{phase_label(6)}: public-health reporting: a `#### 7 days before` or `#### 24 hours " \
                   "before` checklist item must `confirm` `public-health` reporting"
      end

      # --- 7g. round-2 gate findings ---

      # Sentences of a block of text, split after `.`, `!` or `?` followed by whitespace.
      def sentences(text)
        text.gsub(/\s+/, " ").split(/(?<=[.!?])\s+/)
      end

      # 2. Post-rollback count covers Lakeraven EHR's own database.
      test "rollback criteria count entries after the rollback in RPMS and Lakeraven EHR's own database" do
        assert_playbook_exists
        ok = block_matching?(rollback_body, /positive count/i, /RPMS/, /(?:own|Lakeraven EHR(?:'s)?) database/i)
        assert ok, "phase #{phase_label(6)}: post-rollback count: a rollback criteria block must say the `positive " \
                   "count` covers `RPMS` and Lakeraven EHR's `own database` (screenings, in-clinic signed consents " \
                   "and C-CDA import reconciliation sessions are stored there, not in RPMS, so an RPMS-only count " \
                   "cannot see them)"
      end

      # 3. No use of Lakeraven EHR until rollback sign-off.
      test "rollback criteria say nobody uses Lakeraven EHR until rollback sign-off, not even for lookups" do
        assert_playbook_exists
        ok = block_matching?(rollback_body, /rollback sign-off/i, /even for lookups|not even for lookups/i)
        assert ok, "phase #{phase_label(6)}: no rollback sign-off: a rollback criteria block must say that until " \
                   "`rollback sign-off` nobody uses Lakeraven EHR, `not even for lookups` (an open write path must " \
                   "change how Lakeraven EHR is used, not only mean staff keep charting on paper)"
      end

      # 4. Go/no-go written confirmation covers sessions and tokens.
      test "go/no-go criteria require written confirmation that rollback ends open sessions and revokes tokens" do
        assert_playbook_exists
        ok = go_no_go_items.any? do |b|
          b.text.match?(/rollback/i) && b.text.match?(/open sessions?/i) && b.text.match?(/revok/i) &&
            b.text.match?(/in writing|written/i) && b.text.include?("no-go")
        end
        assert ok, "phase #{phase_label(6)}: rollback read-only method: a go/no-go item must say the `written` " \
                   "pre-go-live confirmation of the `rollback` method covers ending `open sessions` and " \
                   "`revoking` issued tokens, not only removing keys, and that without it the answer is `no-go`"
      end

      # 5. 24-hour and 7-day checklist items cover ending open sessions.
      test "24 hours before rollback read-only confirmation covers ending open sessions" do
        assert_playbook_exists
        items = window_items(6, "#### 24 hours before").select { |l| l.match?(/rollback/i) && l.match?(/read-only/i) }
        refute_empty items, "phase #{phase_label(6)}: `#### 24 hours before` has no item about the `rollback` " \
                            "`read-only` method"
        bad = items.grep_v(/open sessions?/i)
        assert_empty bad, "phase #{phase_label(6)}: rollback read-only method: the `#### 24 hours before` rollback " \
                          "read-only item must cover ending `open sessions`, not only removing keys and a test " \
                          "login: #{bad.inspect}"
      end

      test "7 days before downtime drill rehearses ending open sessions" do
        assert_playbook_exists
        items = window_items(6, "#### 7 days before").grep(/downtime drill/i)
        refute_empty items, "phase #{phase_label(6)}: `#### 7 days before` has no `downtime drill` item"
        bad = items.grep_v(/open sessions?/i)
        assert_empty bad, "phase #{phase_label(6)}: rollback read-only method: the `#### 7 days before` " \
                          "`downtime drill` item must rehearse ending `open sessions`: #{bad.inspect}"
      end

      # 6. A failed or unreconciled count is escalated and the data treated as unknown.
      test "rollback criteria escalate a count that cannot be confirmed and treat the data as unknown" do
        assert_playbook_exists
        ok = blocks(rollback_body).any? do |b|
          b.text.match?(/cannot confirm/i) &&
            sentences(b.text).any? { |s| s.match?(/count/i) && s.match?(/escalat|IT contact/i) && s.match?(/unknown/i) }
        end
        assert ok, "phase #{phase_label(6)}: post-rollback count: a rollback criteria block that says `cannot " \
                   "confirm` must say, in one sentence about the `count`, what happens when it fails or does not " \
                   "reconcile: it is `escalated` (or goes to the `IT contact`) and the data is treated as `unknown`"
      end

      # 7. Public-health reporting: the signers' exception does not apply.
      test "go/no-go public-health reporting item says the signers' exception does not apply" do
        assert_playbook_exists
        items = go_no_go_items.select { |b| b.text.match?(/public.health/i) }
        refute_empty items, "phase #{phase_label(6)}: go/no-go criteria have no `public-health` item"
        ok = items.any? { |b| b.text.match?(/exception/i) }
        assert ok, "phase #{phase_label(6)}: public-health reporting: the go/no-go `public-health` item must say " \
                   "the signers' `exception` does not apply to it"
      end

      # --- 7h. owner decision: no sign-in after a rollback ---

      SIGN_IN_NONE = /no one signs in|nobody signs in/i

      # The list item in Open owner decisions about sign-in after a rollback.
      def no_sign_in_decision
        blocks(open_owner_decisions).find do |b|
          b.kind == :item && b.text.match?(/sign(?:s|ed)?[- ]in/i) && b.text.match?(/rollback/i)
        end
      end

      # 1. The decision is recorded, decided, defaults to no sign-in and depends on #134.
      test "open owner decisions record no sign-in after a rollback as a decided owner decision until #134 lands" do
        assert_playbook_exists
        item = no_sign_in_decision
        assert item, "playbook: owner decision, no sign-in after a rollback: `#{OPEN_OWNER_DECISIONS}` must have a " \
                     "list item about sign-in after a rollback"
        refute_includes item.text, OPEN_DECISION,
                        "playbook: owner decision, no sign-in after a rollback: the item is decided by the owner and " \
                        "must not say `#{OPEN_DECISION}` (mark it, for example, `Owner decision`)"
        assert_match(/no sign-in/i, item.text,
                     "playbook: owner decision, no sign-in after a rollback: the item's default must be `no sign-in`")
        assert_match issue_link(134), item.text,
                     "playbook: owner decision, no sign-in after a rollback: the item must link lakeraven-ehr#134 " \
                     "(rollback inside the product) as the dependency for allowing lookups"
        ok = sentences(item.text).any? { |s| s.match?(/relax/i) && s.match?(/landed|lands/i) }
        assert ok, "playbook: owner decision, no sign-in after a rollback: the item must say the owner may `relax` " \
                   "the default only once #134 has `landed`"
      end

      # 2. The decision names the two write paths removing keys cannot block.
      test "the no-sign-in owner decision names consent creation and notification delete and forward" do
        assert_playbook_exists
        item = no_sign_in_decision
        assert item, "playbook: owner decision, no sign-in after a rollback: `#{OPEN_OWNER_DECISIONS}` must have a " \
                     "list item about sign-in after a rollback"
        missing = { "consent creation" => /consent/i, "notification" => /notification/i, "delete" => /delete/i,
                    "forward" => /forward/i }.reject { |_, p| item.text.match?(p) }.keys
        assert_empty missing, "playbook: owner decision, no sign-in after a rollback: the item must name both write " \
                              "paths removing keys cannot block (in-clinic consent creation, and RPMS notification " \
                              "delete and forward); missing #{missing.inspect}"
      end

      # 3. Rollback criteria: no one signs in, nightly copies are the only lookup source, #134 linked.
      test "rollback criteria say no one signs in after a rollback and the nightly paper copies are the only lookup source" do
        assert_playbook_exists
        ok = block_matching?(rollback_body, SIGN_IN_NONE, /nightly/i, /only lookup source/i, issue_link(134))
        assert ok, "phase #{phase_label(6)}: owner decision, no sign-in after a rollback: a rollback criteria block " \
                   "must say that after a rollback `no one signs in` to Lakeraven EHR, that the `nightly` paper " \
                   "copies are the `only lookup source`, and link lakeraven-ehr#134 as what would allow lookups"
      end

      # 4. No test login or "told not to chart" during the rollback.
      test "rollback criteria neither tell staff not to chart nor run a test login during the rollback" do
        assert_playbook_exists
        told = blocks(rollback_body).select { |b| b.text.match?(/told not to chart/i) }.map(&:text)
        assert_empty told, "phase #{phase_label(6)}: owner decision, no sign-in after a rollback: rollback criteria " \
                           "must not say staff are `told not to chart` in Lakeraven EHR (nobody signs in at all): " \
                           "#{told.inspect}"
        logins = blocks(rollback_body).flat_map { |b| sentences(b.text) }
                                      .select { |s| s.match?(/test login/i) && !s.match?(/go-live check/i) }
        assert_empty logins, "phase #{phase_label(6)}: owner decision, no sign-in after a rollback: a `test login` " \
                             "belongs to the `go-live checks`, not the rollback; every rollback criteria sentence " \
                             "mentioning a `test login` must say it is a `go-live check`: #{logins.inspect}"
      end

      # 5. The test login per role group is part of go-live checks.
      test "rollback criteria say the test login per role group is part of go-live checks, not the rollback" do
        assert_playbook_exists
        ok = blocks(rollback_body).any? do |b|
          sentences(b.text).any? { |s| s.match?(/test login/i) && s.match?(/go-live check/i) }
        end
        assert ok, "phase #{phase_label(6)}: owner decision, no sign-in after a rollback: a rollback criteria " \
                   "sentence must say the `test login` per role group is part of the `go-live checks` (the drill " \
                   "and pre-go-live confirmation), not the rollback"
      end

      # 6. After rollback sign-off no one signs in at all.
      test "rollback criteria say no one signs in after rollback sign-off either" do
        assert_playbook_exists
        ok = blocks(rollback_body).any? do |b|
          sentences(b.text).any? { |s| s.match?(/after (?:the )?rollback sign-off/i) && s.match?(SIGN_IN_NONE) }
        end
        assert ok, "phase #{phase_label(6)}: owner decision, no sign-in after a rollback: a rollback criteria " \
                   "sentence must say that `after rollback sign-off` `no one signs in` to Lakeraven EHR at all " \
                   "(not only until sign-off)"
      end

      # 7. Removing keys cannot block consent creation or notification delete and forward.
      test "rollback write block says removing keys cannot block consent creation or notification delete and forward" do
        assert_playbook_exists
        ok = blocks(rollback_body).any? do |b|
          sentences(b.text).any? do |s|
            s.match?(/removing (?:security )?keys/i) && s.match?(/consent/i) && s.match?(/notification/i) &&
              s.match?(/delete/i) && s.match?(/forward/i) && s.match?(/cannot block|can(?:not|'t) be blocked/i)
          end
        end
        assert ok, "phase #{phase_label(6)}: owner decision, no sign-in after a rollback: a rollback criteria " \
                   "sentence must say `removing keys` `cannot block` both `consent` creation and `notification` " \
                   "`delete` and `forward`, so any sign-in after a rollback reopens writes"
      end
    end
  end
end
