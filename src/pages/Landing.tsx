import { Link } from 'react-router-dom';
import { SiteHeader } from '../components/SiteHeader';
import { SiteFooter } from '../components/SiteFooter';
import { Reveal } from '../components/Reveal';
import { Hero } from './landing/Hero';
import { LatestJobs } from './landing/LatestJobs';
import { HowItWorks } from './landing/HowItWorks';
import { CareerTracks } from './landing/CareerTracks';
import { Audiences } from './landing/Audiences';

/**
 * Public landing page (PDF p.1 / p.7). Sections alternate white and soft #F8F6FE:
 * hero (lavender) → latest openings → how it works → career tracks → for companies → call to action.
 */
export default function Landing() {
  return (
    <>
      <a href="#main" className="sr-only focus:not-sr-only focus:absolute focus:left-3 focus:top-3 focus:z-50 focus:rounded focus:bg-white focus:px-3 focus:py-2">Skip to content</a>
      <SiteHeader />
      <main id="main">
        <Hero />
        <LatestJobs />
        <HowItWorks />
        <CareerTracks />
        <Audiences />
        <section className="section-wrap">
          <Reveal>
            <div className="final-cta flex flex-col items-start justify-between gap-6 p-7 sm:p-10 lg:flex-row lg:items-center">
              <div className="max-w-2xl">
                <span className="section-kicker">Your next step starts here</span>
                <h2 className="mt-4 text-2xl font-bold leading-tight sm:text-3xl">Make your preparation count for something.</h2>
                <p className="mt-2 max-w-xl text-body">Create a profile, choose a track, and start building a clearer picture of what you can do.</p>
              </div>
              <Link to="/get-started" className="btn-primary btn-lg shrink-0">Get started</Link>
            </div>
          </Reveal>
        </section>
      </main>
      <SiteFooter />
    </>
  );
}
