defmodule Nimrag.Application do
  @moduledoc false
  use Application

  @impl Application
  def start(_type, _args) do
    children = [{Nimrag.RateLimit, clean_period: :timer.minutes(10)}]

    Supervisor.start_link(children, strategy: :one_for_one, name: Nimrag.Supervisor)
  end
end
