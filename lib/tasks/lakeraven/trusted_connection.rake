# frozen_string_literal: true

namespace :lakeraven_ehr do
  namespace :trusted_connection do
    desc "Check that the app refuses cleartext and sends HSTS (ONC 170.315(d)(9))"
    task check: :environment do
      findings = Lakeraven::EHR::TrustedConnection.findings(Rails.application.config)
      if findings.empty?
        puts "trusted connection: ok"
      else
        findings.each { |finding| warn "trusted connection: #{finding}" }
        abort "trusted connection: #{findings.size} finding(s)"
      end
    end
  end
end
