# frozen_string_literal: true

# ContextBroker acceptance steps — issue #306

Given("a clinician session {string}") do |session_id|
  @context_session_id = session_id
  @context_subscriptions = []
  @context_panels = Hash.new { |h, k| h[k] = [] }
  Lakeraven::EHR::AuditEvent.delete_all
  Lakeraven::EHR::ContextBroker.clear(session_id: session_id)
end

Given("a panel {string} subscribed to context changes for that session") do |channel|
  subscription = Lakeraven::EHR::ContextBroker.subscribe(@context_session_id, channel: channel) do |change|
    @context_panels[channel] << change
  end
  @context_subscriptions << subscription
end

Given("patient {string} is active in that session") do |dfn|
  Lakeraven::EHR::ContextBroker.set_patient(dfn, session_id: @context_session_id)
end

Given("patient {string} with encounter {string} is active in that session") do |dfn, visit_ien|
  broker = Lakeraven::EHR::ContextBroker
  broker.set_patient(dfn, session_id: @context_session_id)
  broker.set_encounter(visit_ien, session_id: @context_session_id)
end

When("the clinician selects patient {string} in that session") do |dfn|
  Lakeraven::EHR::ContextBroker.set_patient(dfn, session_id: @context_session_id)
end

When("the clinician opens encounter {string} in that session") do |visit_ien|
  Lakeraven::EHR::ContextBroker.set_encounter(visit_ien, session_id: @context_session_id)
end

When("a write is attempted for patient {string} without an encounter in that session") do |dfn|
  @context_write_result = :authorized
  begin
    Lakeraven::EHR::ContextBroker.authorize_write!(
      session_id: @context_session_id, patient_dfn: dfn, visit_ien: nil
    )
  rescue Lakeraven::EHR::ContextBroker::ContextMismatch
    @context_write_result = :rejected
  end
end

When("a write is attempted for patient {string} and encounter {string} in that session") do |dfn, visit_ien|
  @context_write_result = :authorized
  begin
    Lakeraven::EHR::ContextBroker.authorize_write!(
      session_id: @context_session_id, patient_dfn: dfn, visit_ien: visit_ien
    )
  rescue Lakeraven::EHR::ContextBroker::ContextMismatch
    @context_write_result = :rejected
  end
end

Then("the panel {string} should have received a context change of type {string} with patient {string}") do |channel, type, dfn|
  events = @context_panels[channel]
  assert events.any?, "Expected panel #{channel} to receive changes, got none"
  match = events.find { |e| e.type == type.to_sym && e.patient_dfn == dfn }
  assert match, "Expected #{type} change for patient #{dfn}, saw: #{events.map { |e| [ e.type, e.patient_dfn ] }}"
end

Then("the panel {string} should have received a context change of type {string} with encounter {string}") do |channel, type, visit_ien|
  events = @context_panels[channel]
  assert events.any?, "Expected panel #{channel} to receive changes, got none"
  match = events.find { |e| e.type == type.to_sym && e.visit_ien == visit_ien }
  assert match, "Expected #{type} change for encounter #{visit_ien}, saw: #{events.map { |e| [ e.type, e.visit_ien ] }}"
end

Then("the panel {string} should have received a patient context change clearing the encounter") do |channel|
  events = @context_panels[channel]
  patient_changes = events.select { |e| e.type == :patient }
  match = patient_changes.last
  assert match, "Expected a patient change with cleared encounter, saw: #{events.map { |e| [ e.type, e.visit_ien ] }}"
  assert_nil match.visit_ien
  refute_nil match.previous_visit_ien, "Expected previous_visit_ien to show the cleared encounter"
  last_patient_index = events.rindex { |e| e.type == :patient }
  prior_encounter = events[0...last_patient_index].reverse.find { |e| e.type == :encounter }
  if prior_encounter
    assert_equal prior_encounter.visit_ien, match.previous_visit_ien
    refute_equal match.patient_dfn, match.previous_visit_ien,
                 "Expected previous_visit_ien to be the prior encounter, not the new patient"
  end
  refute_nil match.previous_patient_dfn, "Expected previous_patient_dfn for a patient switch"
end

Then("the current context for that session should have patient {string} and no encounter") do |dfn|
  current = Lakeraven::EHR::ContextBroker.current(session_id: @context_session_id)
  assert_equal dfn, current[:patient_dfn]
  assert_nil current[:visit_ien]
end

Then("the write should be rejected as a context mismatch") do
  assert_equal :rejected, @context_write_result
end

Then("the write should be authorized") do
  assert_equal :authorized, @context_write_result
end

Then("a security audit event should record the rejected write for patient {string}") do |dfn|
  event = Lakeraven::EHR::AuditEvent.order(:id).last
  assert event, "Expected a security audit row for rejected write"
  assert_equal "security", event.event_type
  assert_equal "C", event.action
  assert_equal "4", event.outcome
  assert_equal "Patient", event.entity_type
  if dfn.nil?
    assert_nil event.entity_identifier
  else
    assert_equal dfn, event.entity_identifier
  end
  assert_match(/outside the current context/i, event.outcome_desc.to_s)
  event.attributes.each_value do |value|
    next if value.nil?

    refute_includes value.to_s, @context_session_id
  end
end
