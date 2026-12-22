/// GraphQL HTTP endpoint plugin for Skein with query DoS guards (size, depth,
/// complexity), introspection toggle, error masking, and a port-based
/// [GraphQLExecutor] contract.
library skein_graphql;

export 'src/analyzer.dart';
export 'src/config.dart';
export 'src/executor.dart';
export 'src/module.dart';
