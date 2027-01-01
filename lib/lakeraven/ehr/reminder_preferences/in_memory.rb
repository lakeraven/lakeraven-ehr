# frozen_string_literal: true

module Lakeraven
  module EHR
    module ReminderPreferences
      class InMemory
        def initialize(prefs = {})
          @prefs = prefs
        end

        def for(dfn) = @prefs[dfn] || @prefs[dfn.to_i]
      end
    end
  end
end
