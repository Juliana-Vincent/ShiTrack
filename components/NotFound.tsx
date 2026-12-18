import Link from "next/link";

export default function NotFound() {
  return (
    <main className="mx-auto max-w-xl p-6">
      <p className="mb-4">This doesn’t exist (anymore).</p>
      <Link href="/" className="btn btn-primary inline-flex items-center">Back to groups</Link>
    </main>
  );
}
