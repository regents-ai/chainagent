defmodule ChainagentWeb.ProductSkillsTest do
  use ExUnit.Case, async: false

  alias ChainagentWeb.PublicPagesController

  @names ~w(chainagent-use chainagent-heartbeat chainagent-daily-sweep chainagent-autotake-loop)
  @base "/.well-known/agent-skills"

  setup do
    original = Application.fetch_env!(:chainagent, :showcase)
    on_exit fn -> Application.put_env(:chainagent, :showcase, original) end
  end

  test "product archives stay public and every digest covers the bytes sent" do
    Application.put_env(:chainagent, :showcase, :off)

    %{"skills" => entries} = "index.json" |> fetch() |> Map.fetch!(:resp_body) |> Jason.decode!()
    assert Enum.map(entries, & &1["name"]) == @names

    for %{"name" => name, "url" => url, "digest" => digest} <- entries do
      assert url == "#{@base}/#{name}.zip"
      archive = fetch(name <> ".zip")
      assert Plug.Conn.get_resp_header(archive, "content-type") == ["application/zip"]

      assert digest ==
               "sha256:" <> Base.encode16(:crypto.hash(:sha256, archive.resp_body), case: :lower)

      assert {:ok, [{~c"SKILL.md", markdown}]} = :zip.extract(archive.resp_body, [:memory])
      assert markdown == fetch(name <> "/SKILL.md").resp_body
    end

    for path <- [
          "ash-stack.zip",
          "ash-stack/SKILL.md",
          "../ash-stack.zip",
          "chainagent-use/../ash-stack/SKILL.md"
        ] do
      assert_raise ChainagentWeb.NotFoundError, fn -> fetch(path) end
    end
  end

  test "local showcase only includes build skills for a loopback visitor" do
    Application.put_env(:chainagent, :showcase, :local)

    remote = fetch("index.json")
    refute remote.resp_body =~ "ash-stack"
    assert_raise ChainagentWeb.NotFoundError, fn -> fetch("ash-stack.zip") end

    local = fetch("index.json", "localhost", {127, 0, 0, 1})
    assert local.resp_body =~ "ash-stack"
    assert Plug.Conn.get_resp_header(local, "cache-control") == ["no-store"]
    assert Plug.Conn.get_resp_header(local, "x-robots-tag") == ["noindex, nofollow"]
    assert fetch("ash-stack.zip", "localhost", {127, 0, 0, 1}).status == 200
    refute fetch("index.json", "localhost", {192, 0, 2, 50}).resp_body =~ "ash-stack"
    refute fetch("index.json", "chainagent.ai", {127, 0, 0, 1}).resp_body =~ "ash-stack"
  end

  defp fetch(path, hostname \\ "chainagent.ai", ip \\ {192, 0, 2, 50}) do
    conn = Plug.Test.conn(:get, "https://#{hostname}#{@base}/#{path}")

    PublicPagesController.agent_skill(%{conn | remote_ip: ip}, %{
      "path" => String.split(path, "/")
    })
  end
end
