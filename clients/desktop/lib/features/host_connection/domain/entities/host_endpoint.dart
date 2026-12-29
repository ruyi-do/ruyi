import 'package:equatable/equatable.dart';

class HostEndpointEntity extends Equatable {
  const HostEndpointEntity({
    required this.baseUrl,
    this.token,
    required this.managed,
    this.hostBinary,
    this.kernelBinary,
  });

  final String baseUrl;
  final String? token;
  final bool managed;
  final String? hostBinary;
  final String? kernelBinary;

  @override
  List<Object?> get props => [baseUrl, token, managed, hostBinary, kernelBinary];
}
