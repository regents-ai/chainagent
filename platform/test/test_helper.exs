ExUnit.start()
Ecto.Adapters.SQL.Sandbox.mode(Chainagent.Repo, :manual)
# Every run starts from the rows migrations put there, whatever an earlier run left.
Chainagent.RealCommits.empty!()
