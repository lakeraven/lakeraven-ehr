# frozen_string_literal: true

namespace :lakeraven_ehr do
  namespace :trusted_connection do
    desc "Check that the app refuses cleartext and sends HSTS (ONC 170.315(d)(9))"
    task check: :environment do
      check = Lakeraven::EHR::TrustedConnection
      findings = check.findings(Rails.application.config, middleware: Rails.application.middleware)
      if findings.empty?
        obligations = check.delegated(Rails.application.config, middleware: Rails.application.middleware)
        unless obligations.is_a?(Array) && obligations.any? &&
               obligations.all? { |obligation| check::OBLIGATIONS.key?(obligation) }
          warn "trusted connection: could not determine the delegated obligation: " \
               "where ActionDispatch::AssumeSSL sits relative to ActionDispatch::SSL in the running middleware stack could not be read"
          abort "trusted connection: could not determine"
        end

        puts "trusted connection: ok"
        obligations.each do |obligation|
          puts "trusted connection: #{obligation}: #{check::OBLIGATIONS.fetch(obligation)}"
        end
      else
        findings.each { |finding| warn "trusted connection: #{finding}" }
        abort "trusted connection: #{findings.size} finding(s)"
      end
    end
  end
end
