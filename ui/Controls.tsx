import {
  useEffect,
  useId,
  useRef,
  useState,
  type ChangeEventHandler,
  type InputHTMLAttributes,
} from "react";
import { invoke } from "@tauri-apps/api/core";
import { Monitor, Moon, Sun, FileUp, ChevronDown } from "lucide-react";

const modes = { system: Monitor, light: Sun, dark: Moon };

export function Appearance() {
  const [mode, choose] = useState(document.documentElement.dataset.appearance ?? "system");
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    let active = true;
    setFailed(false);
    invoke("appearance", { mode }).catch(() => {
      if (active) setFailed(true);
    });
    return () => {
      active = false;
    };
  }, [mode]);
  return (
    <details className="appearance">
      <summary>
        <Sun size={16} /> Appearance <ChevronDown size={16} />
      </summary>
      <fieldset aria-label="Appearance">
        <div>
          {Object.entries(modes).map(([value, Glyph]) => (
            <label key={value} className={mode === value ? "selected" : ""}>
              <input
                type="radio"
                name="appearance"
                value={value}
                checked={mode === value}
                onChange={() => {
                  window.dispatchEvent(new CustomEvent("profile-appearance", { detail: value }));
                  choose(value);
                }}
              />
              <Glyph aria-hidden size={16} />
              {value[0].toUpperCase() + value.slice(1)}
            </label>
          ))}
        </div>
        {failed && (
          <small role="status">
            The title bar could not switch themes. Reopen Profile to retry.
          </small>
        )}
      </fieldset>
    </details>
  );
}

export function ImportJSON({
  label,
  disabled,
  onChange,
}: {
  label: string;
  disabled?: boolean;
  onChange: ChangeEventHandler<HTMLInputElement>;
}) {
  const input = useRef<HTMLInputElement>(null);
  return (
    <>
      <button
        type="button"
        className="import"
        disabled={disabled}
        onClick={() => input.current?.click()}
      >
        <FileUp size={16} /> {label}
      </button>
      <input
        type="file"
        hidden
        accept=".json"
        ref={input}
        disabled={disabled}
        onChange={onChange}
      />
    </>
  );
}

export function RequiredField({
  label,
  ...props
}: InputHTMLAttributes<HTMLInputElement> & { label: string }) {
  const id = useId();
  const [touched, touch] = useState(false);
  const invalid = touched && !props.disabled && !String(props.value ?? "").trim();
  return (
    <div className="field">
      <div className="line field-title">
        <label htmlFor={id}>{label}</label>
        {invalid && (
          <small id={id + "-error"} className="field-error">
            Required
          </small>
        )}
      </div>
      <input
        {...props}
        id={id}
        required
        pattern=".*\S.*"
        aria-invalid={invalid}
        aria-describedby={invalid ? id + "-error" : undefined}
        onBlur={() => touch(true)}
        onInvalid={() => touch(true)}
      />
    </div>
  );
}
