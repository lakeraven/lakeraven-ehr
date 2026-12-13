# frozen_string_literal: true

require "test_helper"

# #1335: staff see the facility's vaccine lot stock by funding source, with
# expired and inactive lots marked, and no lot shown as available that the
# screen cannot vouch for. Read-only. RPMS is stood in for at the gateway, in
# list_lots' real shape: it carries no doses unused (the pinned rpms-rpc does
# not read them), so here doses are unknown and nothing is offerable.
class VaccineLotStockTest < ActionDispatch::IntegrationTest
  include IhsFeatureAvailabilityTestHelper

  TODAY = Date.new(2026, 12, 13)
  PATH = "/lakeraven-ehr/immunizations/lots"
  GATEWAY = Lakeraven::EHR::EligibilityGateway

  # The issue's four lots. Synthetic.
  LOTS = [
    { ien: 1, lot_number: "LOT-A1", vaccine: "MMR", vaccine_code: "03", funding_source: "VFC",
      active: true, expiration_date: Date.new(2027, 6, 30) },
    { ien: 2, lot_number: "LOT-A2", vaccine: "Tdap", vaccine_code: "115", funding_source: "NON-VFC",
      active: true, expiration_date: Date.new(2027, 3, 31) },
    { ien: 3, lot_number: "LOT-A3", vaccine: "HepB", vaccine_code: "08", funding_source: "IHS/Tribal",
      active: true, expiration_date: Date.new(2026, 1, 31) },
    { ien: 4, lot_number: "LOT-A4", vaccine: "Polio", vaccine_code: "10", funding_source: "VFC",
      active: false, expiration_date: Date.new(2027, 9, 30) }
  ].freeze

  setup { @saved_options = Rails.application.config.x.lakeraven_ehr }
  teardown { Rails.application.config.x.lakeraven_ehr = @saved_options }

  def sign_in(keys)
    post "/lakeraven-ehr/test_session", params: { duz: "206", user_type: "provider", user_name: "PROFILE,MD", security_keys: keys }
  end

  def lots_are(lots) = RpmsStandIn.answer(GATEWAY, :list_lots, with: lots)

  def lots_fail_with(error)
    RpmsStandIn.answer(GATEWAY, :list_lots) { raise error }
  end

  def threshold_is(value)
    options = @saved_options.dup
    options[:vaccine_lot_low_stock_threshold] = value
    Rails.application.config.x.lakeraven_ehr = options
  end

  def visit = travel_to(TODAY.to_time.change(hour: 9)) { get PATH }

  def see_stock(lots = LOTS, threshold: nil)
    lots_are(lots)
    threshold_is(threshold)
    sign_in("provider")
    visit
    assert_response :ok
  end

  test "#1335 stock is grouped by funding source, each lot with its vaccine and expiry date" do
    see_stock

    assert_select "#vaccine-lot-stock", count: 1
    assert_equal [ "IHS/Tribal", "NON-VFC", "VFC" ], css_select("section[data-funding]").map { |s| s["data-funding"] }.sort,
      "one section per funding source"
    assert_select "section[data-funding='VFC'] tr[data-lot]", count: 2
    assert_select "section[data-funding='VFC'] tr[data-lot='LOT-A1']", text: /MMR/
    assert_select "section[data-funding='VFC'] tr[data-lot='LOT-A4']", text: /Polio/
    assert_select "section[data-funding='NON-VFC'] tr[data-lot='LOT-A2']", text: /Tdap/
    assert_select "section[data-funding='IHS/Tribal'] tr[data-lot='LOT-A3']", text: /HepB/
    assert_select "tr[data-lot='LOT-A1'] td[data-expires='2027-06-30']", count: 1
    assert_select "tr[data-lot='LOT-A2'] td[data-expires='2027-03-31']", count: 1
    assert_select "tr[data-lot='LOT-A3'] td[data-expires='2026-01-31']", count: 1
    assert_select "tr[data-lot='LOT-A4'] td[data-expires='2027-09-30']", count: 1
  end

  test "#1335 doses unused, which RPMS is not asked for, are said to be not read rather than shown as a number" do
    see_stock

    LOTS.each do |lot|
      assert_select "tr[data-lot='#{lot[:lot_number]}'] td[data-doses]", { count: 1, text: /not read/i }, lot[:lot_number]
    end
  end

  test "#1335 expired and inactive lots are marked, and no lot is offered while its doses are unknown" do
    see_stock

    assert_select "tr[data-lot='LOT-A3'][data-state='expired']", count: 1
    assert_select "tr[data-lot='LOT-A4'][data-state='inactive']", count: 1
    assert_select "tr[data-lot='LOT-A1'][data-state='expired']", count: 0
    assert_select "tr[data-lot='LOT-A1'][data-state='inactive']", count: 0
    assert_select "tr[data-lot][data-offerable='true']", { count: 0 }, "no lot is shown as available (fail closed)"
  end

  test "#1335 a lot with no funding source is listed under not recorded, and one with no expiry date is marked expiry unknown" do
    see_stock([ { ien: 5, lot_number: "LOT-B1", vaccine: "MMR", vaccine_code: "03", funding_source: nil,
                  active: true, expiration_date: Date.new(2027, 6, 30) },
                { ien: 6, lot_number: "LOT-B2", vaccine: "Tdap", vaccine_code: "115", funding_source: "VFC",
                  active: true, expiration_date: nil } ])

    assert_select "section[data-funding='not recorded'] tr[data-lot='LOT-B1']", count: 1
    assert_select "tr[data-lot='LOT-B2'][data-state='expiry unknown']", count: 1
    assert_select "tr[data-lot][data-offerable='true']", count: 0
  end

  test "#1335 a lot that expires today is not marked expired" do
    see_stock([ LOTS.first.merge(expiration_date: TODAY) ])

    assert_select "tr[data-lot='LOT-A1']", count: 1
    assert_select "tr[data-lot='LOT-A1'][data-state='expired']", count: 0
  end

  test "#1335 with no low-stock threshold set, the screen says so and flags no lot" do
    see_stock(threshold: nil)

    assert_select "#low-stock-threshold-not-set", text: /low.stock threshold is not set/i
    assert_select "tr[data-lot]", count: 4
    assert_select "tr[data-low-stock]", count: 0
  end

  test "#1335 with a threshold of 5 and doses not read, no lot is flagged and the screen says low stock cannot be judged" do
    see_stock(threshold: 5)

    assert_select "tr[data-lot]", count: 4
    assert_select "tr[data-low-stock='true']", count: 0
    assert_select "#low-stock-unknown", text: /not read/i
    assert_select "#low-stock-threshold-not-set", count: 0
  end

  test "#1335 the screen is read-only: nothing on it posts to lots, and the route takes GET only" do
    see_stock

    assert_select "form[action*='immunizations/lots']", count: 0
    assert_select "#vaccine-lot-stock form", count: 0
    routes = Lakeraven::EHR::Engine.routes.routes.select { |r| r.path.spec.to_s.start_with?("/immunizations/lots") }
    assert_equal [ [ "vaccine_lot_stock", "GET", "lakeraven/ehr/vaccine_lot_stocks#index" ] ],
      routes.map { |r| [ r.name, r.verb, "#{r.defaults[:controller]}##{r.defaults[:action]}" ] }
  end

  [ RpmsRpc::Client::RpcError.new("broker timeout"), IOError.new("closed stream") ].each do |error|
    test "#1335 when the lot file cannot be read (#{error.class}), the screen says so and shows no lot" do
      lots_fail_with(error)
      threshold_is(5)
      sign_in("provider")
      visit

      assert_response :ok
      assert_select "#vaccine-lot-stock-unread", text: /lot stock could not be read/i
      assert_select "#vaccine-lot-stock", count: 0
      assert_select "tr[data-lot]", count: 0
      assert_select "[data-offerable='true']", count: 0
      assert_select "#vaccine-lot-stock-none", { count: 0 }, "an unread file is not an empty one"
    end
  end

  test "#1335 when RPMS has no lots on file, the screen says that, not that it could not read" do
    see_stock([])

    assert_select "#vaccine-lot-stock-none", text: /no lots on file/i
    assert_select "#vaccine-lot-stock-unread", count: 0
    assert_select "tr[data-lot]", count: 0
  end

  test "#1335 a user who may not chart is refused, and RPMS is not asked for the lots" do
    lots_are(LOTS)
    sign_in("referrals_user")
    visit

    assert_response :forbidden
    assert_empty RpmsStandIn.calls(GATEWAY, :list_lots)
    assert_select "tr[data-lot]", count: 0
  end

  test "#1335 a view-only charting user is refused" do
    lots_are(LOTS)
    sign_in("provider,charting_view_only")
    visit

    assert_response :forbidden
    assert_empty RpmsStandIn.calls(GATEWAY, :list_lots)
  end

  test "#1335 someone not signed in is sent to sign in, and RPMS is not asked for the lots" do
    lots_are(LOTS)
    visit

    assert_redirected_to "/lakeraven-ehr/login"
    assert_empty RpmsStandIn.calls(GATEWAY, :list_lots)
  end
end
