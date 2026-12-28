Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  resources :bookings, only: [:show], param: :reference do
    member do
      post :confirm
      post :cancel
    end
  end

  namespace :api do
    namespace :v1 do
      resources :bookings, only: [:create, :show], param: :reference
    end
  end

  namespace :staff do
    resources :sailings, only: [:show]
    get "settlements/:sailing_id", to: "settlements#show", as: :settlement
  end
end
