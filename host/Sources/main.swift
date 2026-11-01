import Foundation
import Darwin
import ApplicationServices

signal(SIGPIPE, SIG_IGN)
let transport = NativeTransport()
let arguments = CommandLine.arguments
// A build-time constant is mandatory. Origin is never accepted from payloads.
guard arguments.count == 2, originAllowed(arguments[1], allowed: allowedExtensionOrigins) else {
    transport.writeResponse(errorResponse(.origin))
    exit(78)
}
let sessionID = UUID().uuidString.lowercased()
// A busy KakaoTalk answers late; no single accessibility call may hold the host for more than a second.
AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1.0)
var budget = RequestBudget()
let linkFetcher = LinkPreviewFetcher()
let linkQueue = DispatchQueue(label: "sidechat.link-preview", attributes: .concurrent)
let backgroundWork = DispatchGroup()
let chatList = ChatListWalker()
let rooms = RoomSession(chatList: chatList)
let listReader = DeadlineReader<ChatSnapshot>()
let hostLock = HostLock(path: hostLockPath())
// Every exit closes the room windows Sidechat is holding, so KakaoTalk stops marking messages read,
// and puts the chat list back at its top.
func finish(_ code: Int32) -> Never {
    if hostLock.held {
        rooms.closeAll()
        chatList.putBack()
    }
    exit(code)
}
while true {
    do {
        guard let payload = try transport.readFrame() else {
            // Let in-flight background replies reach the extension before exiting.
            _ = backgroundWork.wait(timeout: .now() + 6)
            finish(0)
        }
        guard budget.allow(at: ProcessInfo.processInfo.systemUptime) else { transport.writeResponse(errorResponse(.limit)); finish(65) }
        do {
            let request = try decodeRequest(payload)
            if kakaoCommands.contains(request.command), !hostLock.acquire() {
                guard transport.writeResponse(errorResponse(.hostBusy, id: request.id)) else { finish(74) }
                continue
            }
            switch request.command {
            case "claimHost":
                guard transport.writeResponse(successResponse(id: request.id, data: ["claimed": true])) else { finish(74) }
            case "hello":
                let readOnly = writeCommands.isDisjoint(with: implementedCommands)
                let data: [String: Any] = ["readOnly": readOnly, "capabilities": implementedCommands, "hostVersion": hostVersion, "minExtensionVersion": minimumExtensionVersion]
                guard transport.writeResponse(successResponse(id: request.id, data: data)) else { finish(74) }
            case "openCaptureSettings":
                openCaptureSettings()
                guard transport.writeResponse(successResponse(id: request.id, data: ["opened": true])) else { finish(74) }
            case "getDiagnostics":
                var data = diagnostics()
                data["hostVersion"] = hostVersion
                guard transport.writeResponse(successResponse(id: request.id, data: data)) else { finish(74) }
            case "openAccessibilitySettings":
                requestAccessibility()
                guard transport.writeResponse(successResponse(id: request.id, data: ["opened": true])) else { finish(74) }
            case "getWallpaper":
                let response: [String: Any]
                do { response = successResponse(id: request.id, data: try currentWallpaper()) }
                catch { response = errorResponse(.wallpaperUnavailable, id: request.id) }
                guard transport.writeResponse(response) else { finish(74) }
            case "getMockChats":
                guard transport.writeResponse(boundedListResponse(id: request.id, snapshot: mockSnapshot())) else { finish(74) }
            case "getVisibleChats":
                let response: [String: Any]
                switch listReader.run(timeout: 3, { try chatList.top(sessionID: sessionID) }) {
                case .success(let snapshot): response = boundedListResponse(id: request.id, snapshot: snapshot)
                case .failure(let error): response = errorResponse(error, id: request.id)
                }
                guard transport.writeResponse(response) else { finish(74) }
            case "getChatPage":
                let offset = wholeNumber(request.params["offset"]) ?? 0
                let limit = wholeNumber(request.params["limit"]) ?? maximumPageRooms
                let response: [String: Any]
                switch listReader.run(timeout: 5, { try chatList.page(offset: offset, limit: limit, sessionID: sessionID) }) {
                case .success(let snapshot): response = boundedListResponse(id: request.id, snapshot: snapshot)
                case .failure(let error): response = errorResponse(error, id: request.id)
                }
                guard transport.writeResponse(response) else { finish(74) }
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
            case "openRoom", "getRoomMessages", "closeRoom", "getRoomImage", "getRoomDate", "showInKakao", "sendMessage", "stagePhoto", "sendPhotos":
                let response: [String: Any]
                do {
                    let p = request.params
                    let data: [String: Any]
                    switch request.command {
                    case "openRoom": data = try rooms.open(chatId: p["chatId"] as! String, title: p["title"] as! String, preview: p["preview"] as? String, time: p["time"] as? String, titleRows: wholeNumber(p["titleRows"]), sessionID: sessionID)
                    case "getRoomMessages": data = try rooms.read(token: p["roomToken"] as! String, position: p["position"] as! String)
                    case "getRoomImage": data = try rooms.image(token: p["roomToken"] as! String, imageId: p["imageId"] as! String)
                    case "getRoomDate": data = try rooms.date(token: p["roomToken"] as! String, itemId: p["itemId"] as! String)
                    case "showInKakao": data = try rooms.show(token: p["roomToken"] as! String, itemId: p["itemId"] as! String)
                    case "sendMessage": data = try rooms.sendText(token: p["roomToken"] as! String, text: p["text"] as! String, draftAtOpen: p["draftAtOpen"] as! String)
                    case "stagePhoto": data = try rooms.stagePhoto(token: p["roomToken"] as! String, format: p["format"] as! String, base64: p["base64"] as! String)
                    case "sendPhotos": data = try rooms.sendPhotos(token: p["roomToken"] as! String, stageIds: p["stageIds"] as! [String])
                    default: data = try rooms.close(token: p["roomToken"] as! String, draft: p["draft"] as! String)
                    }
                    response = successResponse(id: request.id, data: data)
                } catch let error as HostError { response = errorResponse(error, id: request.id) }
                guard transport.writeResponse(response) else { finish(74) }
            default: transport.writeResponse(errorResponse(.command, id: request.id))
            }
        } catch let failure as RequestFailure {
            guard transport.writeResponse(errorResponse(failure.error, id: failure.id)) else { finish(74) }
        }
    } catch let error as HostError {
        transport.writeResponse(errorResponse(error)); finish(65)
    } catch {
        transport.writeResponse(errorResponse(.frame)); finish(65)
    }
}
