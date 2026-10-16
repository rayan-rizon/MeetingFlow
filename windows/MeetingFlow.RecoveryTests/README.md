# Managed recovery checks

Run `dotnet test windows/MeetingFlow.RecoveryTests/MeetingFlow.RecoveryTests.csproj` on macOS or Windows.

These tests link the production Whisper service, observable state, resource policy and error formatter against the pinned Whisper.net package. Only WinUI dispatch, logging, preferences, pressure events and Rust language lookup are substituted. Tests never download models or load the native speech runtime. They cover file persistence, interruption safety, locking and failure-state recovery. They do not establish WinUI rendering, native model inference, OS permission behavior or signed installer/update behavior; those require a real Windows host.
