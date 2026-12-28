module Staff
  class SailingsController < ApplicationController
    def show
      @sailing = Sailing.find(params[:id])
      @bookings = @sailing.bookings.order(:reference).to_a
      @status_counts = @bookings.group_by(&:status).transform_values(&:size)
    end
  end
end
