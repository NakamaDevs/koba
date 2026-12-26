defmodule Koba.GitHub.Token do
  @moduledoc "The token stays in memory. Koba does not write it to a file or a log."

  def read do
    with nil <- System.get_env("GITHUB_TOKEN"),
         {token, 0} <- System.cmd("gh", ["auth", "token"]) do
      String.trim(token)
    else
      token when is_binary(token) -> token
      {_output, status} -> raise "gh auth token failed with exit code #{status}"
    end
  end
end
