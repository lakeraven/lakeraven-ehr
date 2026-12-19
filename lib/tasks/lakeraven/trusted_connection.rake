# frozen_string_literal: true

namespace :lakeraven_ehr do
  namespace :trusted_connection do
    desc "Check that the app refuses cleartext and sends HSTS (ONC 170.315(d)(9))"
    task check: :environment do
      check = Lakeraven::EHR::TrustedConnection
      findings = check.findings(Rails.application.config, middleware: Rails.application.middleware)
      if findings.empty?
        puts "trusted connection: ok"
        check.delegated(Rails.application.config, middleware: Rails.application.middleware).each do |obligation|
          puts "trusted connection: #{obligation}: #{check::OBLIGATIONS.fetch(obligation)}"
        end
      else
        findings.each { |finding| warn "trusted connection: #{finding}" }
        abort "trusted connection: #{findings.size} finding(s)"
      end
    end
  end
end
