Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  namespace :api do
    namespace :auth do
      post "senha/esqueci", to: "senhas#esqueci"
      post "senha/redefinir", to: "senhas#redefinir"
      post :signup, to: "registrations#create"
      post :login, to: "sessions#create"
      delete :logout, to: "sessions#destroy"
      get :me, to: "sessions#show"
    end

    resources :propriedades do
      member { patch :contorno }
    end
    resources :culturas
    resources :lotes do
      member { patch :contorno }
    end
    resources :sensores do
      collection do
        post :leitura
      end
      member do
        post :leituras, to: "sensores#leitura"
        patch :posicao
      end
    end
    resources :leituras, only: %i[index create] do
      collection do
        get :diario
        get :horario
      end
    end
    resources :alertas, only: %i[index show update destroy] do
      member do
        patch :resolver
        patch :reabrir
      end
    end
    resources :recomendacoes do
      collection do
        post :gerar
      end
      member do
        patch :aceitar
        patch :rejeitar
      end
    end
    resources :mercado, only: %i[index create]
    resources :clima, only: %i[index create]
    resources :usuarios, only: %i[index show update]
    get :dashboard, to: "dashboard#index"
    get :produtores, to: "usuarios#index"
    get :exportacao, to: "exportacao#index"
    get :logistica, to: "logistica#index"
    get "inteligencia/saude", to: "inteligencia#saude"
    get "inteligencia/analise", to: "inteligencia#analise"
  end

  # Rotas diretas sem o prefixo /api (para compatibilidade e testes diretos)
  scope module: :api do
    scope :auth, as: :direct_auth do
      post :signup, to: "auth/registrations#create"
      post :login, to: "auth/sessions#create"
      delete :logout, to: "auth/sessions#destroy"
      get :me, to: "auth/sessions#show"
    end

    post :signup, to: "auth/registrations#create"
    post :login, to: "auth/sessions#create"
    delete :logout, to: "auth/sessions#destroy"
    get :me, to: "auth/sessions#show"

    resources :propriedades
    resources :culturas
    resources :lotes
    resources :sensores do
      collection do
        post :leitura
      end
    end
    resources :leituras, only: %i[index create] do
      collection do
        get :diario
        get :horario
      end
    end
    resources :alertas do
      member do
        patch :resolver
        patch :reabrir
      end
    end
    resources :recomendacoes do
      collection do
        post :gerar
      end
      member do
        patch :aceitar
        patch :rejeitar
      end
    end
    resources :mercado, only: %i[index create]
    resources :clima, only: %i[index create]
    resources :usuarios, only: %i[index show update]
    get :dashboard, to: "dashboard#index"
    get :produtores, to: "usuarios#index"
  end
end
