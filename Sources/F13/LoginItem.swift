import ServiceManagement

/// Opens F13 at login. Tests use a made-up one instead.
struct LoginItem {
    var status: () -> SMAppService.Status
    var register: () throws -> Void
    var unregister: () throws -> Void

    static var mac: LoginItem {
        let item = SMAppService.mainApp
        return LoginItem(status: { item.status }, register: { try item.register() }, unregister: { try item.unregister() })
    }
}
