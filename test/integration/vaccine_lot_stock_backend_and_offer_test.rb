# frozen_string_literal: true

require "test_helper"

# #1335, round 2: the backend gate, RPMS's refusal, the empty-list wording, and
# what a lot row says about why it is or is not offered. Synthetic data, in
# list_lots' real shape (no doses key).
class VaccineLotStockBackendAndOfferTest < ActionDispatch::IntegrationTest
  include IhsFeatureAvailabilityTestHelper

  TODAY = Date.new(2026, 12, 13)
  PATH = "/lakeraven-ehr/immunizations/lots"
  GATEWAY = Lakeraven::EHR::EligibilityGateway

  setup { @saved_options = Rails.application.config.x.lakeraven_ehr }
  teardown { Rails.application.config.x.lakeraven_ehr = @saved_options }

  def sign_in(keys = "provider")
    post "/lakeraven-ehr/test_session", params: { duz: "206", user_type: "provider", user_name: "PROFILE,MD", security_keys: keys }
  end

  def threshold_is(value)
    options = @saved_options.dup
    options[:vaccine_lot_low_stock_threshold] = value
    Rails.application.config.x.lakeraven_ehr = options
  end

  def visit(headers = {}) = travel_to(TODAY.to_time.change(hour: 9)) { get PATH, headers: headers }

  def lot(**overrides)
    { ien: 1, lot_number: "LOT-C1", vaccine: "MMR", vaccine_code: "03", funding_source: "VFC",
      active: true, expiration_date: Date.new(2027, 6, 30) }.merge(overrides)
  end

  def see(lots, threshold: nil)
    RpmsStandIn.answer(GATEWAY, :list_lots, with: lots)
    threshold_is(threshold)
    sign_in
    visit
    assert_response :ok
  end

  [ "text/html", "application/json", "*/*", "" ].each do |accept|
    test "#1335 a backend without ihs_immunization is answered 404, not a 500, for Accept #{accept.inspect}" do
      with_restricted_backend do
        RpmsStandIn.answer(GATEWAY, :list_lots, with: [ lot ])
        sign_in
        visit("Accept" => accept)

        assert_response :not_found
        assert_match(/not available on this backend/i, response.body)
        assert_empty RpmsStandIn.calls(GATEWAY, :list_lots)
      end
    end
  end

  test "#1335 RPMS's refusal reason is shown, and no lot is" do
    RpmsStandIn.answer(GATEWAY, :list_lots) { raise RpmsRpc::Client::RpcRefusedError.new("no access to the lot file") }
    threshold_is(5)
    sign_in
    visit

    assert_response :ok
    assert_select "#vaccine-lot-stock-unread", text: /no access to the lot file/
    assert_select "tr[data-lot]", count: 0
  end

  test "#1335 the empty-list notice does not claim the file is empty" do
    see([])

    assert_select "#vaccine-lot-stock-none", text: /no lots on file/i
    assert_select "#vaccine-lot-stock-none", text: /incomplete reply/i
  end

  test "#1335 a lot with no vaccine name says not recorded" do
    see([ lot(vaccine: nil) ])

    assert_select "tr[data-lot='LOT-C1'] td", text: "Not recorded", minimum: 1
  end

  test "#1335 a lot both inactive and expired shows both, and is not offered, saying why" do
    see([ lot(active: false, expiration_date: Date.new(2026, 1, 31)) ])

    assert_select "tr[data-lot='LOT-C1'][data-state='inactive']", count: 1
    assert_select "tr[data-lot='LOT-C1']", text: /Inactive, Expired/
    assert_select "tr[data-lot='LOT-C1'] td[data-offered='false']", text: /No: inactive, expired/
  end

  test "#1335 no lot is offered while doses are unread, and the column says why" do
    see([ lot, lot(lot_number: "LOT-C2", expiration_date: nil) ])

    assert_select "tr[data-lot='LOT-C1'] td[data-offered='false']", text: /No: doses unused not read/
    assert_select "tr[data-lot='LOT-C2'] td[data-offered='false']", text: /expiry not recorded, doses unused not read/
    assert_select "td[data-offered='true']", count: 0
    assert_select "th", text: "Offered for administration", minimum: 1
  end

  test "#1335 doses unknown is said whether or not the threshold is set" do
    see([ lot ], threshold: nil)

    assert_select "#low-stock-threshold-not-set", count: 1
    assert_select "#low-stock-unknown", count: 1
  end
end
