Rails.application.routes.draw do
  root "orders#new"

  resources :orders, only: %i[new create show]

  get "up" => "rails/health#show", as: :rails_health_check
end
