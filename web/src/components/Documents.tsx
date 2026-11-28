import { useRef, useState } from "react";

import { api, ApiError, uploadToPresignedPost } from "../api";
import { formatDateTime, titleCase } from "../format";
import type { BookingDocument, DocumentType } from "../types";
import { InlineError, StatusBadge } from "./Ui";

const DOC_TYPES: { value: DocumentType; label: string }[] = [
  { value: "driver_license", label: "Driver's license" },
  { value: "insurance", label: "Insurance certificate" },
  { value: "contract", label: "Signed contract" },
];

const ALLOWED_TYPES = ["application/pdf", "image/jpeg", "image/png"];
const MAX_BYTES = 10 * 1024 * 1024;

export function DocumentPanel({
  bookingId,
  documents,
  canVerify = false,
  onChanged,
}: {
  bookingId: string;
  documents: BookingDocument[];
  canVerify?: boolean;
  onChanged: () => void;
}) {
  const inputRef = useRef<HTMLInputElement>(null);
  const [docType, setDocType] = useState<DocumentType>("driver_license");
  const [file, setFile] = useState<File | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  async function handleUpload() {
    if (!file) {
      setError("Choose a PDF, JPEG, or PNG first.");
      return;
    }
    if (!ALLOWED_TYPES.includes(file.type)) {
      setError("Upload a PDF, JPEG, or PNG.");
      return;
    }
    if (file.size > MAX_BYTES) {
      setError("Documents are limited to 10 MB.");
      return;
    }

    setBusy(true);
    setError(null);
    setNotice(null);

    try {
      const presign = await api.presignDocument(bookingId, {
        doc_type: docType,
        filename: file.name,
        content_type: file.type,
        size_bytes: file.size,
      });
      await uploadToPresignedPost(presign, file);
      if (presign.document_id) {
        await api.confirmDocument(bookingId, presign.document_id);
      }
      setFile(null);
      if (inputRef.current) inputRef.current.value = "";
      setNotice("Upload complete. The fleet desk can verify it now.");
      onChanged();
    } catch (caught) {
      setError(caught instanceof ApiError ? caught.message : "The upload failed. Try again.");
    } finally {
      setBusy(false);
    }
  }

  async function handleDownload(document: BookingDocument) {
    setError(null);
    try {
      const result = await api.downloadDocument(bookingId, document.id);
      window.open(result.download_url, "_blank", "noopener,noreferrer");
    } catch (caught) {
      setError(caught instanceof ApiError ? caught.message : "Could not create a download link.");
    }
  }

  async function handleVerify(document: BookingDocument, status: "verified" | "rejected") {
    setError(null);
    try {
      await api.adminVerifyDocument(document.id, status);
      onChanged();
    } catch (caught) {
      setError(caught instanceof ApiError ? caught.message : "Could not update the document.");
    }
  }

  return (
    <div className="document-panel">
      <div className="document-list">
        {documents.length === 0 ? (
          <p className="muted-copy">
            No documents yet. Add your license before pick-up to skip the counter.
          </p>
        ) : (
          documents.map((document) => (
            <div className="document-row" key={document.id}>
              <div className="document-icon" aria-hidden="true">
                {document.content_type === "application/pdf" ? "PDF" : "IMG"}
              </div>
              <div className="document-meta">
                <strong>{document.filename}</strong>
                <span>
                  {titleCase(document.doc_type)} · {(document.size_bytes / 1024).toFixed(0)} KB ·{" "}
                  {formatDateTime(document.created_at)}
                </span>
              </div>
              <StatusBadge status={document.status} />
              <div className="document-actions">
                {document.status === "uploaded" || document.status === "verified" ? (
                  <button
                    className="text-button"
                    type="button"
                    onClick={() => handleDownload(document)}
                  >
                    Download
                  </button>
                ) : null}
                {canVerify && document.status === "uploaded" ? (
                  <>
                    <button
                      className="text-button"
                      type="button"
                      onClick={() => handleVerify(document, "verified")}
                    >
                      Verify
                    </button>
                    <button
                      className="text-button text-danger"
                      type="button"
                      onClick={() => handleVerify(document, "rejected")}
                    >
                      Reject
                    </button>
                  </>
                ) : null}
              </div>
            </div>
          ))
        )}
      </div>

      <div className="document-upload">
        <div className="field">
          <label htmlFor="document-type">Document type</label>
          <select
            id="document-type"
            value={docType}
            onChange={(event) => setDocType(event.target.value as DocumentType)}
          >
            {DOC_TYPES.map((option) => (
              <option key={option.value} value={option.value}>
                {option.label}
              </option>
            ))}
          </select>
        </div>
        <div className="field">
          <label htmlFor="document-file">File</label>
          <input
            id="document-file"
            ref={inputRef}
            type="file"
            accept=".pdf,.jpg,.jpeg,.png"
            onChange={(event) => setFile(event.target.files?.[0] ?? null)}
          />
          <span className="field-hint">PDF, JPEG, or PNG up to 10 MB.</span>
        </div>
        <button
          className="button button-secondary"
          type="button"
          onClick={handleUpload}
          disabled={busy}
        >
          {busy ? "Uploading…" : "Upload document"}
        </button>
      </div>

      <InlineError message={error} />
      {notice && <p className="inline-notice">{notice}</p>}
    </div>
  );
}
