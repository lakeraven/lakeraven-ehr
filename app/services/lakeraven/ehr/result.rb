# frozen_string_literal: true

module Lakeraven
  module EHR
    # Immutable outcome of an operation that has several expected failure
    # modes a caller branches on. Reference this class as Lakeraven::EHR::Result.
    #
    # success? / failure? tell the two cases apart. On success, error is nil
    # and payload is whatever the operation produced (nil is allowed). On
    # failure, error is a Symbol whose name is not blank after stripping
    # whitespace, and payload is nil — put detail in extras. extras is a
    # frozen Hash of additional detail, {} when the caller passed none.
    #
    # Freezing is shallow. The instance and the extras Hash are frozen;
    # payload and nested extras values are the caller's objects and are not
    # deep-frozen.
    #
    # The constructor fail-closes: a success that carries an error, a failure
    # without a non-blank Symbol error, a failure that carries a payload, and
    # a success flag that is not exactly true or false all raise ArgumentError.
    # Result.failure rejects extras keys in RESERVED_KEYS and names them in
    # the error. Unexpected and infrastructure errors are not wrapped here —
    # they raise, and this class never rescues.
    class Result
      # Keyword names the constructor owns. failure must not accept them as
      # extras, or the splat would override success, error, or payload.
      RESERVED_KEYS = %i[success error payload].freeze

      attr_reader :payload, :error, :extras

      def self.success(payload = nil)
        new(success: true, payload: payload)
      end

      # reason is the error Symbol. Other keywords are stored as extras.
      # A key in RESERVED_KEYS raises ArgumentError naming the offending keys.
      def self.failure(reason, **extras)
        offending = RESERVED_KEYS.select { |key| extras.key?(key) }
        unless offending.empty?
          listed = offending.map(&:inspect).join(", ")
          raise ArgumentError, "reserved keys cannot be passed as extras: #{listed}"
        end

        new(success: false, error: reason, **extras)
      end

      def initialize(success:, payload: nil, error: nil, **extras)
        validate!(success, payload, error)
        @success = success
        @payload = payload
        @error = error
        # dup so freezing extras cannot freeze a Hash the caller still holds.
        # The freeze is shallow: values nested in extras stay the caller's.
        @extras = extras.dup.freeze
        freeze
      end

      def success? = @success

      def failure? = !@success

      # Value equality. Components are compared with ==, so 1 and 1.0 match.
      def ==(other)
        other.instance_of?(self.class) &&
          @success == other.success? &&
          payload == other.payload &&
          error == other.error &&
          extras == other.extras
      end

      # Hash equality. Components are compared with eql? so this agrees with
      # #hash: Result.success(1).eql?(Result.success(1.0)) is false.
      def eql?(other)
        other.instance_of?(self.class) &&
          @success.eql?(other.success?) &&
          payload.eql?(other.payload) &&
          error.eql?(other.error) &&
          extras.eql?(other.extras)
      end

      def hash
        [ self.class, @success, payload, error, extras ].hash
      end

      private

      def validate!(success, payload, error)
        unless success.equal?(true) || success.equal?(false)
          raise ArgumentError, "success must be exactly true or false"
        end

        raise ArgumentError, "a success cannot carry an error" if success && !error.nil?
        return if success

        raise ArgumentError, "a failure carries no payload" unless payload.nil?
        return if error.is_a?(Symbol) && !error.name.strip.empty?

        raise ArgumentError, "a failure requires a non-empty Symbol error"
      end
    end
  end
end
