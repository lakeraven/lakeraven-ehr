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
                      1218, 1273, 1274, 1275, 1336, 1344 ].freeze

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
    end
  end
end
