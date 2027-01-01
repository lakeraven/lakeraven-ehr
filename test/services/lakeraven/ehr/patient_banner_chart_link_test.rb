# frozen_string_literal: true

require "test_helper"

module Lakeraven
  module EHR
    class PatientBannerChartLinkTest < ActiveSupport::TestCase
      PatientStub = Struct.new(:dfn, :display_name, :dob, :sex) do
        def age_on(_date) = nil
      end

      def allergies = AllergyListStatus.not_loaded

      test "a displayed patient with a canonical dfn carries the chart link dfn" do
        banner = PatientBanner.for_patient(PatientStub.new(7, "TESTPATIENT,ONE"), allergies: allergies, show_clear: true, open_dfn: "7")
        assert_equal "7", banner.chart_link_dfn
      end

      test "an open dfn that canonicalises to the patient's dfn carries the link" do
        banner = PatientBanner.for_patient(PatientStub.new(7, "TESTPATIENT,ONE"), allergies: allergies, show_clear: true, open_dfn: "007")
        assert_equal "7", banner.chart_link_dfn
      end

      test "an open dfn naming another patient carries no chart link dfn" do
        banner = PatientBanner.for_patient(PatientStub.new(7, "TESTPATIENT,ONE"), allergies: allergies, show_clear: true, open_dfn: "8")
        assert_nil banner.chart_link_dfn
      end

      test "no open dfn carries no chart link dfn" do
        banner = PatientBanner.for_patient(PatientStub.new(7, "TESTPATIENT,ONE"), allergies: allergies, show_clear: true, open_dfn: nil)
        assert_nil banner.chart_link_dfn
      end

      test "the chart's own banner carries no chart link dfn" do
        banner = PatientBanner.for_chart(PatientStub.new(7, "TESTPATIENT,ONE"), allergies)
        assert_nil banner.chart_link_dfn
      end

      test "a non-canonical dfn carries no chart link dfn" do
        [ 0, nil, "abc", "-3" ].each do |bad|
          banner = PatientBanner.for_patient(PatientStub.new(bad, "TESTPATIENT,ONE"), allergies: allergies, show_clear: true, open_dfn: bad)
          assert_nil banner.chart_link_dfn, "dfn #{bad.inspect}"
        end
      end

      test "empty, closed and unopened-route banners carry no chart link dfn" do
        assert_nil PatientBanner.empty.chart_link_dfn
        assert_nil PatientBanner.closed.chart_link_dfn
        assert_nil PatientBanner.unopened_route("2").chart_link_dfn
      end
    end
  end
end
