module ApplicationHelper
  def money(cents)
    value = cents.to_i
    sign = value.negative? ? "-" : ""
    digits = value.abs
    "#{sign}USD #{digits / 100}.#{format("%02d", digits % 100)}"
  end

  def payload_total_cents(payload, schema_version)
    data = payload || {}
    if schema_version.to_i == 0
      whole, fraction = data["total"].to_s.split(".", 2)
      (whole.to_i * 100) + fraction.to_s.ljust(2, "0")[0, 2].to_i
    else
      data["total_cents"].to_i
    end
  end

  def payload_legs(payload, schema_version)
    data = payload || {}
    legs = schema_version.to_i == 0 ? data.dig("ticket", "legs") : data["segments"]
    Array(legs).each_with_index.map do |leg, index|
      if schema_version.to_i == 0
        { position: index + 1, code: leg["segment"], fare_class: leg["class"], fare_cents: payload_total_cents({ "total" => leg["fare"] }, 0) }
      else
        { position: index + 1, code: leg["code"], fare_class: leg["fare_class"], fare_cents: leg["fare_cents"].to_i }
      end
    end
  end
end
