import CarPlay

/// To, czego ekran samochodu potrzebuje od systemu: stos szablonów i jedno okno modalne.
///
/// Prawdziwą implementacją jest `CPInterfaceController`. Druga, `CarPlayRehearsal`, służy do próby ekranu
/// w symulatorze, bez samochodu — pilnuje tych samych zasad kategorii, za które CarPlay zamyka aplikację.
@MainActor
protocol CarPlayInterface: AnyObject {
    var eventDelegate: (any CPInterfaceControllerDelegate)? { get set }
    /// Szablony na stosie, od ekranu startowego.
    var stack: [CPTemplate] { get }
    var modal: CPTemplate? { get }
    func showRoot(_ template: CPTemplate, completion: @escaping @MainActor (Bool, String?) -> Void)
    func push(_ template: CPTemplate, completion: @escaping @MainActor (Bool) -> Void)
    func present(_ template: CPTemplate, completion: @escaping @MainActor () -> Void)
    func dismissModal()
    func popToRoot()
}

extension CPInterfaceController: CarPlayInterface {
    var eventDelegate: (any CPInterfaceControllerDelegate)? {
        get { delegate }
        set { delegate = newValue }
    }

    var stack: [CPTemplate] {
        templates
    }

    var modal: CPTemplate? {
        presentedTemplate
    }

    func showRoot(_ template: CPTemplate, completion: @escaping @MainActor (Bool, String?) -> Void) {
        setRootTemplate(template, animated: false) { success, error in
            let problem: String? = error.map { String(describing: $0) }
            Task { @MainActor in
                completion(success, problem)
            }
        }
    }

    func push(_ template: CPTemplate, completion: @escaping @MainActor (Bool) -> Void) {
        pushTemplate(template, animated: true) { success, _ in
            Task { @MainActor in
                completion(success)
            }
        }
    }

    func present(_ template: CPTemplate, completion: @escaping @MainActor () -> Void) {
        presentTemplate(template, animated: true) { _, _ in
            Task { @MainActor in
                completion()
            }
        }
    }

    func dismissModal() {
        dismissTemplate(animated: true, completion: { _, _ in })
    }

    func popToRoot() {
        popToRootTemplate(animated: true, completion: { _, _ in })
    }
}
