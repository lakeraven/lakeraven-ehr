# frozen_string_literal: true

SYNTHETIC_DRUG_NDC = "00000-0000-01"
SYNTHETIC_DILUENT_NDC = "00000-0000-02"
SYNTHETIC_VIAL_NDC = "00000-0000-03"

Given("a task protocol service with default seeded definitions") do
  @task_protocol_service = Lakeraven::EHR::TaskProtocolService.new
end

Given("an IV admixture order with synthetic NDCs and drug volume {int} mL") do |volume_ml|
  @protocol_order = {
    "drug_ndc" => SYNTHETIC_DRUG_NDC,
    "diluent_ndc" => SYNTHETIC_DILUENT_NDC,
    "drug_volume_ml" => volume_ml
  }
  @protocol_id = "iv_admixture"
end

Given("a lyophilized reconstitution order with synthetic NDCs and diluent volume {int} mL") do |volume_ml|
  @protocol_order = {
    "vial_ndc" => SYNTHETIC_VIAL_NDC,
    "diluent_ndc" => SYNTHETIC_DILUENT_NDC,
    "diluent_volume_ml" => volume_ml
  }
  @protocol_id = "lyophilized_reconstitution"
end

When("I start the IV admixture protocol") do
  @protocol_id = "iv_admixture"
  @last_protocol_result = @task_protocol_service.start(protocol_id: @protocol_id, order: @protocol_order)
  assert @last_protocol_result.success?, @last_protocol_result.error.inspect
  @protocol_run = @last_protocol_result.payload
end

When("I start the lyophilized reconstitution protocol") do
  @protocol_id = "lyophilized_reconstitution"
  @last_protocol_result = @task_protocol_service.start(protocol_id: @protocol_id, order: @protocol_order)
  assert @last_protocol_result.success?, @last_protocol_result.error.inspect
  @protocol_run = @last_protocol_result.payload
end

def barcode_value_for_step(step, order)
  if step.id.include?("diluent")
    order["diluent_ndc"]
  elsif step.id.include?("vial")
    order["vial_ndc"]
  else
    order["drug_ndc"]
  end
end

def numeric_value_for_step(step, order)
  if step.id.include?("diluent")
    order["diluent_volume_ml"]
  else
    order["drug_volume_ml"]
  end
end

def submit_current_step_answer(value: nil, unit: nil)
  step = @protocol_run.current_step
  refute_nil step, "no current step on run"

  case step.modality
  when :confirm
    modality = :confirm
    value = true if value.nil?
    unit = nil
  when :barcode
    modality = :barcode
    value = barcode_value_for_step(step, @protocol_order) if value.nil?
    unit = nil
  when :numeric_entry
    modality = :numeric_entry
    value = numeric_value_for_step(step, @protocol_order) if value.nil?
    unit = unit || "mL"
  else
    raise "unsupported modality #{step.modality}"
  end

  @last_protocol_result = @task_protocol_service.submit(
    @protocol_run,
    step_id: step.id,
    modality: modality,
    value: value,
    unit: unit
  )
end

When("I complete each protocol step by answering with the correct verification data") do
  while @protocol_run.status == :active
    submit_current_step_answer
    assert @last_protocol_result.success?,
           "step #{@protocol_run.current_step&.id} failed: #{@last_protocol_result.error.inspect}"
  end
end

When("I confirm hand hygiene") do
  submit_current_step_answer(value: true)
  assert @last_protocol_result.success?, @last_protocol_result.error.inspect
end

When("I scan barcode {string} for the current step") do |barcode|
  submit_current_step_answer(value: barcode)
end

When("I scan the ordered drug NDC for the current step") do
  submit_current_step_answer(value: @protocol_order["drug_ndc"])
end

When("I enter numeric volume {string} mL for the current step") do |volume|
  submit_current_step_answer(value: volume, unit: "mL")
end

Then("the protocol run should be complete") do
  assert_equal :complete, @protocol_run.status
  assert_nil @protocol_run.current_step
end

Then("the run should have no hold reason") do
  assert_nil @protocol_run.hold_reason
end

Then("the protocol submission should fail with verification error {symbol}") do |reason|
  refute @last_protocol_result.success?
  assert_equal :verification_failed, @last_protocol_result.error
  assert_equal reason, @last_protocol_result.extras[:reason]
end

Then("the protocol run should be held with reason {symbol}") do |reason|
  assert_equal :held, @protocol_run.status
  assert_equal reason, @protocol_run.hold_reason
  assert_nil @protocol_run.current_step
end
