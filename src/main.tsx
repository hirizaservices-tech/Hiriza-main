import { StrictMode } from 'react';
import ReactDOM from 'react-dom/client';
import { BrowserRouter } from 'react-router-dom';
import App from './App';
import { AuthProvider } from './auth/AuthProvider';
import { DarkModeInitializer } from './components/DarkModeInitializer';
import './index.css';

ReactDOM.createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <BrowserRouter>
      <AuthProvider>
        <DarkModeInitializer>
          <App />
        </DarkModeInitializer>
      </AuthProvider>
    </BrowserRouter>
  </StrictMode>,
);
