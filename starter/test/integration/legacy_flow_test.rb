require "test_helper"

class LegacyFlowTest < ActionDispatch::IntegrationTest
  def json_body
    JSON.parse(response.body)
  end

  def post_json(path, body)
    post path, params: body.to_json, headers: { "CONTENT_TYPE" => "application/json", "ACCEPT" => "application/json" }
  end

  test "legacy v0 booking detail keeps its golden JSON" do
    get "/api/v1/bookings/HW-1001"
    assert_response :success
    body = json_body
    assert_equal "HW-1001", body["reference"]
    assert_equal 0, body["schema_version"]
    assert_equal "held", body["status"]
    assert_equal({
      "schema_version" => 0,
      "passenger" => { "code" => "P-001", "name" => "Avery Quill" },
      "sailing" => { "code" => "HW-101", "route" => "Pier Nine to Lantern Cay" },
      "ticket" => { "legs" => [
        { "segment" => "HW-101-01", "fare" => "12.50", "class" => "deck" },
        { "segment" => "HW-101-02", "fare" => "7.25", "class" => "cabin" }
      ] },
      "discount" => { "type" => "islander", "percent" => 15 },
      "total" => "16.79",
      "status" => "held"
    }, body["payload"])
  end

  test "legacy v0 cancelled booking keeps string amounts and status" do
    get "/api/v1/bookings/HW-1003"
    assert_response :success
    payload = json_body["payload"]
    assert_equal "cancelled", payload["status"]
    assert_equal "15.38", payload["total"]
    assert_kind_of String, payload["ticket"]["legs"].first["fare"]
    assert_equal "islander", payload["discount"]["type"]
  end

  test "legacy v1 booking detail keeps integer cents" do
    get "/api/v1/bookings/HW-1002"
    assert_response :success
    body = json_body
    assert_equal 1, body["schema_version"]
    assert_equal "confirmed", body["status"]
    payload = body["payload"]
    assert_equal 2475, payload["total_cents"]
    assert_equal 1800, payload["segments"].first["fare_cents"]
    assert_equal "student", payload["discount"]["kind"]
    assert_equal "USD", payload["currency"]
  end

  test "api create stores a new held booking and reports its total" do
    payload = {
      "schema_version" => 1,
      "passenger_code" => "P-001",
      "passenger_name" => "Avery Quill",
      "sailing_code" => "HW-102",
      "segments" => [{ "code" => "HW-102-01", "fare_cents" => 2000, "fare_class" => "deck" }],
      "discount" => { "kind" => "student", "percent" => 10 },
      "currency" => "USD",
      "total_cents" => 1800,
      "status" => "held"
    }
    post_json "/api/v1/bookings", { reference: "HW-TEST-001", schema_version: 1, payload: payload }
    assert_response :created
    body = json_body
    assert_equal "HW-TEST-001", body["reference"]
    assert_equal "held", body["status"]
    assert_equal 1800, body["payload"]["total_cents"]
    assert_equal 1, body["schema_version"]

    get "/api/v1/bookings/HW-TEST-001"
    assert_response :success
    assert_equal 1800, json_body.dig("payload", "total_cents")
  end

  test "booking page shows status, total and refundable amount" do
    get "/bookings/HW-1001"
    assert_response :success
    assert_includes response.body, %(data-test="booking-reference">HW-1001<)
    assert_includes response.body, %(data-test="booking-status">held<)
    assert_includes response.body, %(data-test="booking-total">USD 16.79<)
    assert_includes response.body, %(data-test="booking-refundable">USD 16.79<)
  end

  test "html confirm and cancel update booking status" do
    post "/bookings/HW-1001/confirm", params: { operation_id: "baseline-confirm-1" }
    assert_response :redirect
    get "/bookings/HW-1001"
    assert_response :success
    assert_includes response.body, %(data-test="booking-status">confirmed<)

    post "/bookings/HW-1001/cancel", params: { operation_id: "baseline-cancel-1" }
    assert_response :redirect
    get "/bookings/HW-1001"
    assert_response :success
    assert_includes response.body, %(data-test="booking-status">cancelled<)
    assert_includes response.body, %(data-test="booking-refundable">USD 0.00<)
  end

  test "staff manifest shows counts and remaining seats" do
    sailing = Sailing.find_by!(code: "HW-101")
    get "/staff/sailings/#{sailing.id}"
    assert_response :success
    assert_includes response.body, %(data-test="seats-remaining">36<)
    assert_includes response.body, %(data-test="orders-held">2<)
    assert_includes response.body, %(data-test="orders-confirmed">2<)
    assert_includes response.body, "HW-1002"
  end

  test "staff settlement preview shows legacy ledger rows and net" do
    sailing = Sailing.find_by!(code: "HW-101")
    get "/staff/settlements/#{sailing.id}"
    assert_response :success
    assert_includes response.body, %(data-test="settlement-net">USD 34.74<)
    assert_equal 6, response.body.scan(%(data-test="posting")).size
  end
end
