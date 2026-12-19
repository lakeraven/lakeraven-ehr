# frozen_string_literal: true

require_relative "../../test/support/gateway_stubs"

# Canonical Cucumber gateway stubs. Steps, hooks, and helpers called from
# steps share @gateway_stubs: live_stack reads it, and part2 pushes restore
# procs the helper cannot express.
World(GatewayStubs)

Before { begin_gateway_stubs }

After { restore_gateway_stubs }
