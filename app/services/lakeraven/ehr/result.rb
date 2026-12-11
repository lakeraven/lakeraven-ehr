# frozen_string_literal: true

module Lakeraven
  module EHR
    # Immutable outcome of an operation that has several expected failure
    # modes a caller branches on. Reference this class as Lakeraven::EHR::Result.
    #
    # success? / failure? tell the two cases apart. On success, error is nil
    # and payload is whatever the operation produced (nil is allowed). On
    # failure, error is a non-empty Symbol and payload is nil unless the
    # caller passed one. extras is a frozen Hash of additional detail, {}
    # when the caller passed none.
    #
    # The constructor fail-closes: a success that carries an error, a failure
    # without a Symbol error, and a success flag that is not exactly true or
    # false all raise ArgumentError. Unexpected and infrastructure errors are
    # not wrapped here — they raise, and this class never rescues.
    class Result
      attr_reader :payload, :error, :extras

      def self.success(payload = nil)
        new(success: true, payload: payload)
      end

      # reason is the error Symbol. Keyword arguments are stored as extras.
      def self.failure(reason, **extras)
        new(success: false, error: reason, **extras)
      end

      def initialize(success:, payload: nil, error: nil, **extras)
        validate!(success, error)
        @success = success
        @payload = payload
        @error = error
        # dup so freezing extras cannot freeze a Hash the caller still holds.
        @extras = extras.dup.freeze
        freeze
      end

      def success? = @success

      def failure? = !@success

      # Value equality over the success flag, payload, error, and extras.
      def ==(other)
        eql?(other)
      end

      def eql?(other)
        other.instance_of?(self.class) &&
          @success == other.success? &&
          payload == other.payload &&
          error == other.error &&
          extras == other.extras
      end

      def hash
        [ self.class, @success, payload, error, extras ].hash
      end

      private

      def validate!(success, error)
        unless success.equal?(true) || success.equal?(false)
          raise ArgumentError, "success must be exactly true or false"
        end

        raise ArgumentError, "a success cannot carry an error" if success && !error.nil?
        return if success
        return if error.is_a?(Symbol) && !error.name.empty?

        raise ArgumentError, "a failure requires a non-empty Symbol error"
      end
    end
  end
end
