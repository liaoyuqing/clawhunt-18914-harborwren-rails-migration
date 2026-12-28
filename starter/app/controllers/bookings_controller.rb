class BookingsController < ApplicationController
  before_action :load_booking

  def show
  end

  def confirm
    case @booking.status
    when "held"
      @booking.update!(status: "confirmed")
      redirect_to booking_path(@booking.reference), notice: "Booking confirmed."
    when "confirmed"
      redirect_to booking_path(@booking.reference), notice: "Booking already confirmed."
    else
      redirect_to booking_path(@booking.reference), alert: "Cancelled bookings cannot be confirmed."
    end
  end

  def cancel
    if %w[held confirmed].include?(@booking.status)
      @booking.update!(status: "cancelled")
      @booking.sailing&.decrement!(:seats_taken)
      redirect_to booking_path(@booking.reference), notice: "Booking cancelled."
    else
      redirect_to booking_path(@booking.reference), alert: "Booking is already cancelled."
    end
  end

  private

  def load_booking
    @booking = Booking.find_by!(reference: params[:reference])
  end
end
