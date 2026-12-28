module Staff
  class SettlementsController < ApplicationController
    def show
      @sailing = Sailing.find(params[:sailing_id])
      @entries = LedgerEntry.joins(:booking).where(bookings: { sailing_id: @sailing.id }).includes(:booking).order(:id)
      @net_cents = @entries.sum(&:amount_cents)
    end
  end
end
