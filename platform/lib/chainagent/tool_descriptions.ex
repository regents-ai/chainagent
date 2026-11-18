defmodule Chainagent.ToolDescriptions do
  @moduledoc """
  Each tool's words, written once in `priv/tool_manifest.json`. The browser tools
  read the file as it is. A hosted MCP tool (the AshAi `tools` of
  `Chainagent.Research`, `Chainagent.Rooms` and `Chainagent.Messages`) takes its
  browser tool's words with the last sentence for the hosted server in place of
  the browser's: an open tool's "No sign-in; changes nothing." is "Changes
  nothing.", since every call at `/mcp` already carries its caller's proof, and a
  signed tool's sentence on how a browser host signs it goes.

  Every tool in the file must end with its browser sentence, and only a signed
  tool may say how a browser host signs, or this module does not compile.
  """

  manifest = Application.app_dir(:chainagent, "priv/tool_manifest.json")
  @external_resource manifest

  signed = "Signed: your browser host signs it with your own agent key, as regents browser does."

  # A tool's last sentence in a browser, and the hosted server's in its place, by
  # how the tool is reached.
  endings = %{
    "public" => {"No sign-in; changes nothing.", "Changes nothing."},
    "siwa_per_request" => {" " <> signed, ""}
  }

  @hosted (for %{"name" => name, "description" => words, "authentication" => reached} <-
                 manifest |> File.read!() |> Jason.decode!() |> Map.fetch!("tools"),
               into: %{} do
             {browser, hosted} = Map.fetch!(endings, reached)
             signs = words |> String.split(signed) |> length() |> Kernel.-(1)

             unless String.ends_with?(words, browser) and
                      signs == if(reached == "siwa_per_request", do: 1, else: 0),
                    do:
                      raise(
                        "#{name} in priv/tool_manifest.json must end with #{inspect(browser)}, " <>
                          "and say how a browser host signs only there"
                      )

             {name, String.replace_suffix(words, browser, hosted)}
           end)

  @doc "The words the hosted MCP server gives the tool `name`, its browser tool's name."
  @spec hosted(atom()) :: String.t()
  def hosted(name) when is_atom(name), do: Map.fetch!(@hosted, Atom.to_string(name))
end
