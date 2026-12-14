Rails.application.routes.draw do
  # Returns 200 if the app boots with no exceptions, otherwise 500.
  get "up" => "rails/health#show", as: :rails_health_check

  resource :session, only: %i[new create destroy]

  resources :checks, path: "websites" do
    resource :pause, only: %i[create destroy]
    resource :ping_token, path: "ping-token", only: :update
  end

  # Heartbeat pings from servers (public; the token is the credential).
  match "ping/:token" => "pings#create", via: %i[get post], as: :ping, format: false
  post "ping/:token/fail" => "pings#failure", as: :ping_failure, format: false
  # Anything else under /ping (GET .../fail, PUT, ...) is a bare 404, never a
  # routing error, which would log the path with its token.
  match "ping/*token" => "pings#not_found", via: :all, format: false

  resource :alerts, only: %i[show create]

  resource :websites_file, path: "import-export", only: %i[show create]
  resource :board_link, path: "board-link", only: %i[show update]
  get "board/:token" => "boards#show", as: :board

  root "checks#index"
end
