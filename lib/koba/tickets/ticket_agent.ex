defmodule Koba.Tickets.TicketAgent do
  @moduledoc "One durable agent for each issue. It holds the issue title and the last finding."
  use Jido.Agent, name: "koba_ticket"

  state do
    # A map with string keys and JSON values, so that a stored record does not
    # depend on the Finding struct.
    schema(Jido.Joi.object(%{ticket: Jido.Joi.map() |> Jido.Joi.default(%{})}))
  end

  routes do
    signal_source("/koba/tickets")

    route "ticket.observed", as: :observed do
      action %{ticket: ticket},
        schema: Jido.Joi.object(%{ticket: Jido.Joi.map()}),
        context: context do
        {:ok, %{context.agent_state | ticket: ticket}}
      end
    end
  end
end
