import TDxNavlib

/// Whether this build has the real 3DxWare bridge or the stub (built with OPENORBITAL_NO_NAVLIB=1, for CI and for
/// contributors without the driver). A release is always real: scripts/build.sh refuses a stub.
public enum NavlibKind {
    public static var isStub: Bool { TDxNavlibSession.isStub }
    /// "real" or "stub", as `OpenOrbital --version` prints it.
    public static var name: String { isStub ? "stub" : "real" }
}
