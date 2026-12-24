defmodule Koba.Tickets.TicketAgent do
  @moduledoc "One durable agent for each issue. It holds the last finding."
  use Jido.Agent, name: "koba_ticket"

  state do
    # A map with string keys and JSON values, so that a stored record does not
    # depend on the Finding struct.
    schema(Jido.Joi.object(%{finding: Jido.Joi.map() |> Jido.Joi.default(%{})}))
  end

  routes do
    signal_source("/koba/tickets")

    route "ticket.observed", as: :observed do
      action %{finding: finding},
        schema: Jido.Joi.object(%{finding: Jido.Joi.map()}),
        context: context do
        {:ok, %{context.agent_state | finding: finding}}
      end
    end
  end
end
