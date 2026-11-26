import Foundation

// Placeholder for task 3. Fails closed: sudo treats a non-zero exit as "no password provided".
FileHandle.standardError.write(Data("bumpbar-askpass: not implemented yet\n".utf8))
exit(1)
