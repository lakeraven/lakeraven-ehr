# frozen_string_literal: true

# Development only: bin/setup runs db:seed, which installs the synthetic consent
# templates. Deployed environments install templates only by running
# `bin/rails lakeraven_ehr:consent_templates:install` by hand.
Lakeraven::EHR::ConsentTemplate.install_defaults! if Rails.env.development?
