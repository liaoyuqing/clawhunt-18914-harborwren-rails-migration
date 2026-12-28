module Api
  module V1
    class BookingsController < ApplicationController
      skip_forgery_protection
      rescue_from ActiveRecord::RecordNotFound, with: :not_found

      def show
        booking = Booking.find_by!(reference: params[:reference])
        render json: booking_json(booking)
      end

      def create
        body = request.request_parameters
        version = Integer(body["schema_version"], exception: false)
        return render_error(422, "invalid_schema_version") unless [0, 1].include?(version)
        payload = body["payload"]
        return render_error(422, "payload_required") unless payload.is_a?(Hash)

        status = payload["status"].presence || "held"
        return render_error(422, "invalid_status") unless Booking::STATUSES.include?(status)
        codes = extract_codes(payload, version)
        passenger = Passenger.find_by(code: codes[:passenger])
        sailing = Sailing.find_by(code: codes[:sailing])
        return render_error(422, "unknown_passenger") unless passenger
        return render_error(422, "unknown_sailing") unless sailing

        reference = body["reference"].presence || "HW-NEW-#{SecureRandom.hex(3).upcase}"
        return render_error(409, "duplicate_reference") if Booking.exists?(reference: reference)

        adjusted = payload.deep_dup
        adjusted["status"] = status
        adjusted["total"] = format("%d.%02d", *cents_parts(legacy_quoted_total(adjusted, version))) if version == 0
        adjusted["total_cents"] = legacy_quoted_total(adjusted, version) if version == 1

        booking = nil
        ActiveRecord::Base.transaction do
          booking = Booking.create!(reference: reference, schema_version: version, status: status,
            passenger: passenger, sailing: sailing, payload: adjusted)
          sailing.increment!(:seats_taken) if %w[held confirmed].include?(status)
        end
        render json: booking_json(booking), status: :created
      end

      private

      def extract_codes(payload, version)
        if version == 0
          { passenger: payload.dig("passenger", "code"), sailing: payload.dig("sailing", "code") }
        else
          { passenger: payload["passenger_code"], sailing: payload["sailing_code"] }
        end
      end

      # Controller-local pricing with floating-point rounding; the callback uses another formula.
      def legacy_quoted_total(payload, version)
        legs = version == 0 ? Array(payload.dig("ticket", "legs")) : Array(payload["segments"])
        base = legs.sum { |leg| version == 0 ? (leg["fare"].to_f * 100).round : leg["fare_cents"].to_i }
        percent = payload.dig("discount", "percent").to_i
        base - (base * percent / 100.0).round
      end

      def cents_parts(cents)
        [cents / 100, cents % 100]
      end

      def booking_json(booking)
        {
          reference: booking.reference,
          schema_version: booking.schema_version,
          status: booking.status,
          payload: booking.display_payload
        }
      end

      def not_found
        render_error(404, "booking_not_found")
      end

      def render_error(status, code)
        render json: { error: { code: code } }, status: status
      end
    end
  end
end
