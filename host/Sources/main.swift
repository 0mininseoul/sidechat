import Foundation
import Darwin

signal(SIGPIPE, SIG_IGN)
let transport = NativeTransport()
let arguments = CommandLine.arguments
// A build-time constant is mandatory. Origin is never accepted from payloads.
guard arguments.count == 2,
      allowedExtensionOrigin.range(of: "\\Achrome-extension://[a-p]{32}/\\z", options: .regularExpression) != nil,
      arguments[1] == allowedExtensionOrigin else {
    transport.writeResponse(errorResponse(.origin))
    exit(78)
}
let sessionID = UUID().uuidString.lowercased()
var budget = RequestBudget()
let linkFetcher = LinkPreviewFetcher()
let linkQueue = DispatchQueue(label: "sidechat.link-preview", attributes: .concurrent)
let backgroundWork = DispatchGroup()
while true {
    do {
        guard let payload = try transport.readFrame() else {
            // Let in-flight background replies reach the extension before exiting.
            _ = backgroundWork.wait(timeout: .now() + 6)
            exit(0)
        }
        guard budget.allow(at: ProcessInfo.processInfo.systemUptime) else { transport.writeResponse(errorResponse(.limit)); exit(65) }
        do {
            let request = try decodeRequest(payload)
            switch request.command {
            case "hello":
                let readOnly = writeCommands.isDisjoint(with: implementedCommands)
                guard transport.writeResponse(successResponse(id: request.id, data: ["readOnly": readOnly, "capabilities": implementedCommands])) else { exit(74) }
            case "getMockChats":
                guard transport.writeResponse(boundedListResponse(id: request.id, snapshot: mockSnapshot())) else { exit(74) }
            case "getVisibleChats":
                let (result, timedOut) = readVisibleWithDeadline(sessionID: sessionID)
                let response: [String: Any]
                switch result {
                case .success(let snapshot): response = boundedListResponse(id: request.id, snapshot: snapshot)
                case .failure(let error): response = errorResponse(error, id: request.id)
                }
                guard transport.writeResponse(response) else { exit(74) }
                // A blocked OS call must not outlive this native host process.
                if timedOut { exit(75) }
            case "getLinkPreview":
                let id = request.id
                let url = URL(string: request.params["url"] as? String ?? "")
                linkQueue.async(group: backgroundWork) {
                    let response: [String: Any]
                    do {
                        guard let url else { throw HostError.linkBlocked }
                        response = successResponse(id: id, data: try linkFetcher.preview(url).json)
                    } catch let error as HostError { response = errorResponse(error, id: id) }
                    catch { response = errorResponse(.linkFailed, id: id) }
                    transport.writeResponse(response)
                }
            default: transport.writeResponse(errorResponse(.command, id: request.id))
            }
        } catch let failure as RequestFailure {
            guard transport.writeResponse(errorResponse(failure.error, id: failure.id)) else { exit(74) }
        }
    } catch let error as HostError {
        transport.writeResponse(errorResponse(error)); exit(65)
    } catch {
        transport.writeResponse(errorResponse(.frame)); exit(65)
    }
}
