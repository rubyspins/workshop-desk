Rails.application.routes.draw do
  root "workshops#index"

  get "login" => "sessions#new", as: :login
  post "login" => "sessions#create"
  post "logout" => "sessions#destroy", as: :logout
  resource :session
  resources :passwords, param: :token

  resources :workshops, except: :destroy do
    member do
      get :poster
      post :cancel
    end
    resources :bookings, only: :create
  end
  resources :bookings, only: :index do
    post :cancel, on: :member
  end

  namespace :api do
    resources :workshops, only: :show do
      resources :bookings, only: :create
    end
    resources :bookings, only: :destroy
    match "*path", to: "errors#not_found", via: :all
  end

  get "up" => "health#up"
  get "ready" => "health#ready"
  if !Rails.env.production? || ENV["WORKSHOP_TEST_ROUTES"] == "1"
    get "__test__/boom" => "health#boom"
  end
end
