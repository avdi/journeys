Rails.application.routes.draw do
  root "orders#new"

  resources :orders, only: %i[new create show] do
    post :cancel, on: :member
  end

  get "up" => "rails/health#show", as: :rails_health_check
end
