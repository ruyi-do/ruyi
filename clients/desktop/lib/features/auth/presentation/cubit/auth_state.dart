import 'package:equatable/equatable.dart';

enum AuthStatus { initial, loading, loaded, saving, saved, failure }

class AuthState extends Equatable {
  const AuthState({
    this.status = AuthStatus.initial,
    this.entries = const {},
    this.errorMessage,
  });

  final AuthStatus status;
  final Map<String, String> entries;
  final String? errorMessage;

  AuthState copyWith({
    AuthStatus? status,
    Map<String, String>? entries,
    String? errorMessage,
    bool clearError = false,
  }) {
    return AuthState(
      status: status ?? this.status,
      entries: entries ?? this.entries,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }

  @override
  List<Object?> get props => [status, entries, errorMessage];
}
