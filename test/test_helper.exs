Application.put_env(:fasp_ex, :tesla_adapter, Tesla.Mock)
Application.put_env(:fasp_ex, :adapter, Fasp.TestAdapter)
# the RFC 9421 debug lines would fill the captured logs; the warnings under test stay
Logger.configure(level: :warning)

ExUnit.start()
